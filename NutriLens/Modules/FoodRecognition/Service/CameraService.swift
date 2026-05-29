//
//  CameraService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  AÇIKLAMA:
//  Bu dosya uygulamanın en kritik bileşenidir.
//  AVFoundation framework'ünü kullanarak:
//    1. Kamerayı açar ve kapatır
//    2. Her kareyi (frame) yakalar
//    3. Yakalanan kareyi ML işleme için hazır hale getirir
//    4. Düşük gecikme (low-latency) için özel kuyruk yönetimi yapar
//
//  NEDEN AYRI BİR SERVİS?
//  ViewController kamera kodunu bilmemeli. Servis, kamerayı
//  soyutlar (abstraction). Test etmek, mock yazmak kolaylaşır.
//

import AVFoundation
import UIKit
import Combine

// MARK: - CameraServiceProtocol
/// Dependency Injection ve Unit Test için protocol tanımlıyoruz.
/// ViewModel gerçek CameraService yerine MockCameraService de kullanabilir.
protocol CameraServiceProtocol: AnyObject {
    var previewLayer: AVCaptureVideoPreviewLayer { get }
    var framePublisher: AnyPublisher<CMSampleBuffer, Never> { get }
    func startSession()
    func stopSession()
    func requestCameraPermission(completion: @escaping (Bool) -> Void)
}

// MARK: - CameraService
final class CameraService: NSObject, CameraServiceProtocol {

    // MARK: - AVFoundation Çekirdeği

    /// AVCaptureSession: Kamera akışının merkez koordinatörü.
    /// Tüm input (kamera) ve output (video çıktısı) buraya bağlanır.
    private let captureSession = AVCaptureSession()

    /// Video çıktısı. Her kareyi delegate callback ile alırız.
    /// Bu delegate, ML işleme için ham kare verisini bize iletir.
    private let videoOutput = AVCaptureVideoDataOutput()

    /// Preview katmanı — kullanıcının kamerayı görebileceği UIView'a eklenir.
    /// ViewController bu layer'ı kendi view'una mount eder.
    private(set) lazy var previewLayer: AVCaptureVideoPreviewLayer = {
        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspectFill  // Ekranı tam doldur, kırp
        return layer
    }()

    // MARK: - Combine Publisher (Reaktif Veri Akışı)

    /// Yakalanan her video karesini Combine stream'i olarak yayınlar.
    /// ViewModel bu publisher'a subscribe olur ve ML'ye besler.
    ///
    /// NEDEN COMBINE?
    /// Delegate callback yerine Combine kullanmak:
    ///   - Backpressure yönetimi sağlar (ML yetişemezse kare atlar)
    ///   - ViewModel'de .debounce, .throttle eklemek kolaylaşır
    ///   - Test edilebilirliği artırır
    private let frameSubject = PassthroughSubject<CMSampleBuffer, Never>()

    var framePublisher: AnyPublisher<CMSampleBuffer, Never> {
        frameSubject.eraseToAnyPublisher()
    }

    // MARK: - Kuyruk Yönetimi (Kritik Performans Noktası)

    /// Kamera frame'lerini işlemek için özel bir arka plan kuyruğu.
    /// Main thread'i ASLA kameraya verme — UI donar.
    ///
    /// QoS .userInitiated: Kullanıcının aktif beklediği işler için.
    /// Frame yakalama ve ML işleme bu kuyrukta yapılır.
    private let sessionQueue = DispatchQueue(
        label: "com.nutrilens.camera.session",
        qos: .userInitiated
    )

    /// ML çıkarımı (inference) için ayrı bir kuyruk.
    /// Kamera kuyruğunu ML işlemesi bloke etmemesi için ayrılır.
    private let processingQueue = DispatchQueue(
        label: "com.nutrilens.camera.processing",
        qos: .userInitiated,
        attributes: .concurrent  // Paralel işlem için concurrent
    )

    // MARK: - Durum Takibi

    /// Kameranın aktif olup olmadığını takip eder.
    /// Thread-safe okuma için @Published + DispatchQueue kombinasyonu kullanılır.
    private var isSessionRunning = false

    // MARK: - Setup

    /// CameraService oluşturulduğunda çağrılır.
    /// Ağır işlemler (kamera kurulumu) lazy olarak sessionQueue'da yapılır.
    override init() {
        super.init()
        sessionQueue.async { [weak self] in
            self?.configureSession()
        }
    }

    // MARK: - Kamera Yapılandırması

    /// AVCaptureSession'ı adım adım kurar.
    /// Bu metod sessionQueue'da çalışır — main thread'i bloklamamak için.
    private func configureSession() {

        // Session kalitesini ayarla.
        // .hd1280x720: ML için yeterli çözünürlük, gereksiz bellek tüketimini önler.
        // .photo kalitesi çok yüksek → ML gecikmesi artar.
        captureSession.sessionPreset = .hd1280x720

        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }

        // ADIM 1: Giriş cihazını (arka kamera) al
        guard let camera = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .back  // Tabak fotoğrafı için arka kamera
        ) else {
            print("❌ Kamera bulunamadı")
            return
        }

        // ADIM 2: Kamerayı optimize et — gıda fotoğrafı için özel ayarlar
        configureCamera(camera)

        // ADIM 3: Input olarak session'a ekle
        guard let cameraInput = try? AVCaptureDeviceInput(device: camera),
              captureSession.canAddInput(cameraInput) else {
            print("❌ Kamera input eklenemedi")
            return
        }
        captureSession.addInput(cameraInput)

        // ADIM 4: Video output'u yapılandır
        configureVideoOutput()
    }

    /// Kamera cihazını gıda fotoğrafı için optimize eder.
    /// Otomatik fokus + beyaz denge → doğru renk analizi kritik.
    private func configureCamera(_ camera: AVCaptureDevice) {
        do {
            try camera.lockForConfiguration()
            defer { camera.unlockForConfiguration() }

            // Sürekli otofokus — kullanıcı tabağı hareket ettirince yeniden odaklanır
            if camera.isFocusModeSupported(.continuousAutoFocus) {
                camera.focusMode = .continuousAutoFocus
            }

            // Sürekli otomatik beyaz denge — ışık koşullarına göre adapte olur
            // Gıda rengi analizi için doğru beyaz denge kritik önem taşır
            if camera.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                camera.whiteBalanceMode = .continuousAutoWhiteBalance
            }

            // Sürekli otomatik pozlama — lokal ve parlak ortamlara adapte olur
            if camera.isExposureModeSupported(.continuousAutoExposure) {
                camera.exposureMode = .continuousAutoExposure
            }

        } catch {
            print("⚠️ Kamera konfigürasyon hatası: \(error)")
        }
    }

    /// Video output'u ML için optimize eder.
    /// Piksel formatı ve delegate ayarlanır.
    private func configureVideoOutput() {

        // ML modelleri genellikle BGRA veya YCbCr formatını bekler.
        // kCVPixelFormatType_32BGRA: CoreML Vision ile doğrudan uyumlu,
        // ekstra dönüşüm maliyeti olmadan çalışır.
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]

        // ML işleme yetişemezse eski kareleri at, yeni kareyi al.
        // alwaysDiscardsLateVideoFrames = true → bellek sızıntısını önler.
        videoOutput.alwaysDiscardsLateVideoFrames = true

        // Frame callback'leri processingQueue'da çağır.
        // Bu sayede kamera akışı ve ML işlemesi paralel çalışır.
        videoOutput.setSampleBufferDelegate(self, queue: processingQueue)

        guard captureSession.canAddOutput(videoOutput) else {
            print("❌ Video output eklenemedi")
            return
        }
        captureSession.addOutput(videoOutput)

        // Video yönünü portrait olarak sabitle
        if let connection = videoOutput.connection(with: .video) {
            connection.videoRotationAngle = 90 // Portrait orientation
        }
    }

    // MARK: - Session Kontrolü

    /// Kamera akışını başlatır.
    /// sessionQueue'da çalışır — main thread'i bloklamamak için.
    func startSession() {
        sessionQueue.async { [weak self] in
            guard let self, !self.captureSession.isRunning else { return }
            self.captureSession.startRunning()
            self.isSessionRunning = true
            print("✅ Kamera oturumu başladı")
        }
    }

    /// Kamera akışını durdurur.
    /// App background'a geçince, ekran değişince çağrılmalı.
    /// Pil ömrü ve gizlilik açısından kritik.
    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self, self.captureSession.isRunning else { return }
            self.captureSession.stopRunning()
            self.isSessionRunning = false
            print("🛑 Kamera oturumu durduruldu")
        }
    }

    // MARK: - İzin Yönetimi

    /// Kamera iznini kullanıcıdan ister.
    /// iOS, kamera iznini ilk kullanımda bir kez sorar.
    /// İzin reddedilirse kullanıcıyı Ayarlar'a yönlendirmek gerekir.
    func requestCameraPermission(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {

        case .authorized:
            // İzin daha önce verilmiş
            completion(true)

        case .notDetermined:
            // İlk kez sorulacak
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { completion(granted) }
            }

        case .denied, .restricted:
            // İzin reddedilmiş veya kısıtlı (ebeveyn kontrolü vb.)
            DispatchQueue.main.async { completion(false) }

        @unknown default:
            DispatchQueue.main.async { completion(false) }
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate
/// Her video karesi yakalandığında bu metod çağrılır.
/// Bu, kamera akışının kalbi — her kareyi frameSubject'e gönderir.
extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // CMSampleBuffer: Ham video karesi verisi.
        // Bu veriyi Combine publisher üzerinden yayınlıyoruz.
        // ViewModel bunu alıp ML servisine iletecek.
        frameSubject.send(sampleBuffer)
    }

    /// Bu kare geciktiği için atlandı. Debug amaçlı log.
    func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // Prodüksiyonda bu log'u kaldır veya metric'e gönder.
        // Sık drop oluyorsa sessionPreset'i düşürmeyi düşün.
        #if DEBUG
        print("⚠️ Kare atlandı — ML işlemesi yavaş olabilir")
        #endif
    }
}

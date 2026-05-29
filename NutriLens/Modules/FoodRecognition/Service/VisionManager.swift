//
//  VisionManager.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//
//  VisionManager.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  Bu sınıf uygulamanın "beyin" katmanıdır.
//  AVFoundation (kamera) ile CoreML/Vision (yapay zeka) arasındaki
//  tüm koordinasyonu tek bir yerden yönetir.
//
//  3 TEMEL SORUMLULUK:
//  ┌─────────────────────────────────────────────────────────┐
//  │  1. THROTTLING     → 30fps → 1-2fps (AI'ya uygun hız)  │
//  │  2. INFERENCE      → VNCoreMLRequest pipeline           │
//  │  3. BROADCAST      → Delegate + Combine ile bildirim   │
//  └─────────────────────────────────────────────────────────┘
//
//  NEDEN SİNGLETON?
//  Kamera oturumu ve ML modeli ağır kaynaklardır.
//  Birden fazla instance olması bellek sızıntısına ve
//  çakışan kamera oturumlarına yol açar.
//  Singleton → tek oturum, tek model instance, tek kaynak.
//
//  NEDEN HEM DELEGATE HEM COMBINE?
//  UIKit/Storyboard → Delegate (geleneksel, Storyboard bağlantısı kolay)
//  ViewModel/SwiftUI  → Combine (reaktif, @Published ile uyumlu)
//  İkisini sunmak, mimariyi her iki kullanım senaryosuna açık tutar.
//

import AVFoundation
import Vision
import CoreML
import Combine
import UIKit

// MARK: - VisionAnalysisState
/// VisionManager'ın anlık durumunu temsil eden state makinesi.
/// Her state, UI'ın ne göstereceğini belirler.
/// Enum kullanmak "boolean flag karmaşasını" önler.
///
/// ❌ Kötü pratik: isAnalyzing = true, hasResult = false, hasError = false...
/// ✅ İyi pratik: state = .analyzing
enum VisionAnalysisState: Equatable {
    case idle               // Kamera açık, analiz bekleniyor
    case analyzing          // CoreML inference devam ediyor
    case result(FoodItem)   // Başarılı tanıma
    case lowConfidence(FoodItem, Float) // Tanıma var ama güven düşük
    case failed(VisionManagerError)     // Hata durumu

    // Equatable için custom implementation — associated value karşılaştırması
    static func == (lhs: VisionAnalysisState, rhs: VisionAnalysisState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.analyzing, .analyzing): return true
        case (.result(let a), .result(let b)):         return a.id == b.id
        case (.failed(let a), .failed(let b)):         return a == b
        default: return false
        }
    }
}

// MARK: - VisionManagerError
/// ML pipeline'ında oluşabilecek tüm hataları kapsayan tip-güvenli enum.
/// String yerine enum → switch ile exhaustive hata yönetimi sağlanır.
enum VisionManagerError: Error, Equatable, LocalizedError {
    case modelLoadFailed
    case pixelBufferUnavailable
    case inferenceTimeout
    case noObservationsReturned
    case underMinimumConfidence(actual: Float, required: Float)

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed:
            return "AI modeli yüklenemedi. Uygulamayı yeniden başlatın."
        case .pixelBufferUnavailable:
            return "Kamera karesi alınamadı."
        case .inferenceTimeout:
            return "Analiz zaman aşımına uğradı."
        case .noObservationsReturned:
            return "Model herhangi bir sonuç üretemedi."
        case .underMinimumConfidence(let actual, let required):
            return String(format: "Güven skoru yetersiz: %.0f%% (min: %.0f%%)",
                          actual * 100, required * 100)
        }
    }
}

// MARK: - VisionManagerDelegate
/// Storyboard/UIKit tabanlı ekranlar bu protokolü uygular.
/// ViewController'lar bu delegate'i implemente ederek sonuçları alır.
///
/// KULLANIM:
///   class ViewController: UIViewController, VisionManagerDelegate {
///       func visionManager(_ manager: VisionManager, didDetect item: FoodItem) { ... }
///   }
protocol VisionManagerDelegate: AnyObject {
    /// Başarılı tanıma sonucu
    func visionManager(_ manager: VisionManager, didDetect foodItem: FoodItem)

    /// State değişimi (analyzing, idle, vb.)
    func visionManager(_ manager: VisionManager, didChangeState state: VisionAnalysisState)

    /// Hata oluştu
    func visionManager(_ manager: VisionManager, didFail error: VisionManagerError)
}

// MARK: - VisionManager (Singleton)
final class VisionManager: NSObject {

    // MARK: - Singleton
    /// Uygulama genelinde tek instance. Thread-safe erişim.
    static let shared = VisionManager()

    // MARK: - Dışarıya Açık API

    /// UIKit/Storyboard için delegate
    weak var delegate: VisionManagerDelegate?

    /// Combine tabanlı ViewModel'ler için publisher
    /// Herhangi bir ekran bu publisher'a subscribe olabilir.
    let statePublisher = CurrentValueSubject<VisionAnalysisState, Never>(.idle)

    /// Anlık durum. KVO veya Combine ile gözlemlenebilir.
    private(set) var currentState: VisionAnalysisState = .idle {
        didSet {
            // State değişince hem delegate'i hem Combine'ı bilgilendir
            notifyStateChange(currentState)
        }
    }

    // MARK: - AVFoundation

    private let captureSession = AVCaptureSession()
    private let videoOutput    = AVCaptureVideoDataOutput()

    /// AVPreviewLayer — ViewController'ın view'una mount edilecek
    private(set) lazy var previewLayer: AVCaptureVideoPreviewLayer = {
        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspectFill
        return layer
    }()

    // MARK: - Kuyruk Mimarisi
    //
    //  ┌──────────────────────────────────────────────────────┐
    //  │  sessionQueue (serial)   → Kamera başlat/durdur     │
    //  │  analysisQueue (serial)  → ML inference (tek sıra)  │
    //  │  DispatchQueue.main      → UI güncellemesi           │
    //  └──────────────────────────────────────────────────────┘
    //
    //  analysisQueue'nun SERIAL olması kritik:
    //  Concurrent olsaydı, bir önceki inference bitmeden
    //  yeni bir tane başlayabilirdi → race condition riski.

    private let sessionQueue  = DispatchQueue(label: "com.nutrilens.vision.session",  qos: .userInitiated)
    private let analysisQueue = DispatchQueue(label: "com.nutrilens.vision.analysis", qos: .userInitiated)

    // MARK: - Throttling Mekanizması
    //
    //  PROBLEM: AVFoundation saniyede 30 kare üretir.
    //  CoreML inference ~200-400ms sürer.
    //  30fps → 30 istek/sn, ama kapasite ~2-3 istek/sn
    //  → Kuyruk birikir → bellek patlar → app çöker.
    //
    //  ÇÖZÜM — İki katlı koruma:
    //  1. lastAnalysisTime: Zaman tabanlı throttle (800ms)
    //  2. isProcessing flag: Eş zamanlı inference engeli
    //
    //  Sonuç: Max ~1.25 analiz/saniye → telefon soğuk kalır.

    /// Son analizin başladığı zaman. Throttle hesabında kullanılır.
    private var lastAnalysisTime: TimeInterval = 0

    /// Minimum iki analiz arasındaki süre (saniye).
    /// 0.8s = saniyede max ~1.25 analiz.
    /// Daha iyi doğruluk istiyorsan 0.5'e, pil tasarrufu için 1.2'ye çek.
    var throttleInterval: TimeInterval = 0.8

    /// Şu an aktif bir inference var mı?
    /// Bu flag, analysisQueue'nun boş olmadığı anlarda yeni işlemi engeller.
    private var isProcessing = false

    // MARK: - CoreML / Vision

    /// Vision'ın CoreML sarmalayıcısı. Lazy: ilk kullanımda yüklenir.
    /// Model yoksa nil döner — graceful degradation sağlanır.
    private lazy var visionModel: VNCoreMLModel? = loadVisionModel()

    /// Minimum kabul edilebilir güven eşiği.
    /// Bu değerin altındaki sonuçlar .lowConfidence state'ine düşer.
    var minimumConfidenceThreshold: Float = 0.65

    // MARK: - Post-Processing Servisi
    private let postProcessor = FoodAnalysisPostProcessor()

    // MARK: - Init (private → Singleton zorunluluğu)
    private override init() {
        super.init()
        sessionQueue.async { self.configureSession() }
    }

    // MARK: - Model Yükleme

    /// CoreML modelini güvenli şekilde yükler.
    /// Hata durumunda nil döner — app çökmez, graceful degradation.
    private func loadVisionModel() -> VNCoreMLModel? {
        /*
         ── GERÇEK MODEL ENTEGRASYONU (Phase 3'te aktif olacak) ──

         1. PyTorch modelini export et:
            model.eval()
            example_input = torch.rand(1, 3, 224, 224)
            torch.onnx.export(model, example_input, "FoodClassifier.onnx")

         2. ONNX → CoreML dönüşümü (Terminal'de):
            pip install coremltools
            python3 convert_model.py

         3. Xcode'a sürükle: FoodClassifier.mlpackage

         4. Aşağıyı uncomment et:
            guard let mlModel = try? FoodClassifier(configuration: config()).model,
                  let visionModel = try? VNCoreMLModel(for: mlModel)
            else { return nil }
            return visionModel
        */

        // Phase 2: Mock inference için nil dön
        // MLInferenceService.performMockInference() devreye girer.
        #if DEBUG
        print("⚠️ VisionManager: Gerçek model yok, mock inference aktif.")
        #endif
        return nil
    }

    // MARK: - Kamera Konfigürasyonu

    private func configureSession() {
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }

        // Çözünürlük: 720p — ML için yeterli, 4K gereksiz yük
        captureSession.sessionPreset = .hd1280x720

        // Arka kamera
        guard
            let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input  = try? AVCaptureDeviceInput(device: camera),
            captureSession.canAddInput(input)
        else { return }

        captureSession.addInput(input)
        optimizeCamera(camera)

        // Video output ayarları
        // kCVPixelFormatType_32BGRA: Vision framework ile doğrudan uyumlu
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true  // ← Throttling'in temel taşı

        // Frame callback'leri analysis queue'da çağır
        videoOutput.setSampleBufferDelegate(self, queue: analysisQueue)

        guard captureSession.canAddOutput(videoOutput) else { return }
        captureSession.addOutput(videoOutput)

        // Portrait orientasyon
        videoOutput.connection(with: .video)?.videoRotationAngle = 90
    }

    private func optimizeCamera(_ device: AVCaptureDevice) {
        guard let _ = try? device.lockForConfiguration() else { return }
        defer { device.unlockForConfiguration() }

        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            device.whiteBalanceMode = .continuousAutoWhiteBalance
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }

    // MARK: - Public Kontrol API'si

    /// Kamera iznini kontrol eder, varsa oturumu başlatır.
    func start(completion: @escaping (Result<Void, VisionManagerError>) -> Void) {
        requestPermission { [weak self] granted in
            guard let self else { return }
            guard granted else {
                completion(.failure(.modelLoadFailed))
                return
            }
            self.sessionQueue.async {
                if !self.captureSession.isRunning {
                    self.captureSession.startRunning()
                }
                DispatchQueue.main.async { completion(.success(())) }
            }
        }
    }

    /// Kamera oturumunu durdurur. Pil ve gizlilik için kritik.
    func stop() {
        sessionQueue.async { [weak self] in
            self?.captureSession.stopRunning()
            self?.isProcessing = false
        }
        setState(.idle)
    }

    // MARK: - İzin Yönetimi

    private func requestPermission(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default:
            DispatchQueue.main.async { completion(false) }
        }
    }

    // MARK: - State Yönetimi

    private func setState(_ newState: VisionAnalysisState) {
        DispatchQueue.main.async { [weak self] in
            self?.currentState = newState
        }
    }

    /// Hem delegate'i hem Combine publisher'ını bilgilendir.
    private func notifyStateChange(_ state: VisionAnalysisState) {
        // Combine: ViewModel'ler subscribe olmuşsa
        statePublisher.send(state)

        // Delegate: UIKit/Storyboard ViewController'lar
        delegate?.visionManager(self, didChangeState: state)

        // Özel bildirimler
        switch state {
        case .result(let item):
            delegate?.visionManager(self, didDetect: item)
        case .failed(let error):
            delegate?.visionManager(self, didFail: error)
        default:
            break
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate
/// Her video karesi yakalandığında bu metod çalışır.
/// İki katlı throttling burada devreye girer.
extension VisionManager: AVCaptureVideoDataOutputSampleBufferDelegate {

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // ── KORU KATMANI 1: Zaman Tabanlı Throttle ──────────────────
        // Son analizden bu yana yeterli süre geçmedi mi? → Atla.
        let now = CACurrentMediaTime()   // Date() yerine CACurrentMediaTime kullan
                                         // CACurrentMediaTime monotonic clock: daha hassas ve tutarlı
        guard now - lastAnalysisTime >= throttleInterval else { return }

        // ── KORU KATMANI 2: Eş Zamanlı İşlem Engeli ─────────────────
        // Önceki inference hâlâ devam ediyorsa yeni işlemi başlatma.
        // Bu, analysis queue'nun dolup taşmasını önler.
        guard !isProcessing else { return }

        // Her iki koruma geçildi → işlemi başlat
        lastAnalysisTime = now
        isProcessing = true

        // ADIM 1: CMSampleBuffer → CVPixelBuffer
        // Vision framework, ham kamera verisini CVPixelBuffer olarak bekler.
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            isProcessing = false
            setState(.failed(.pixelBufferUnavailable))
            return
        }

        // ADIM 2: "Analiz Ediliyor" bildirimini UI'a gönder (main thread)
        // Bu bildirim, ViewController'da scan animasyonunu tetikler.
        setState(.analyzing)

        // ADIM 3: Inference'ı başlat
        performInference(on: pixelBuffer)
    }
}

// MARK: - CoreML / Vision Inference Pipeline
extension VisionManager {

    /// CVPixelBuffer üzerinde Vision inference'ı çalıştırır.
    ///
    /// PIPELINE:
    /// CVPixelBuffer → VNImageRequestHandler → VNCoreMLRequest
    /// → [VNClassificationObservation] → FoodAnalysisPostProcessor → FoodItem
    private func performInference(on pixelBuffer: CVPixelBuffer) {

        // Gerçek model yok → mock inference (Phase 2 geliştirme modu)
        guard let model = visionModel else {
            performMockInference()
            return
        }

        // ── GERÇEK VISION PIPELINE ──────────────────────────────────

        // VNCoreMLRequest: Vision'ın CoreML modeline iş talebi
        let request = VNCoreMLRequest(model: model) { [weak self] request, error in
            defer { self?.isProcessing = false }   // Her durumda flag'i sıfırla

            if let error {
                self?.setState(.failed(.inferenceTimeout))
                print("❌ VisionManager inference hatası: \(error)")
                return
            }

            // Vision sonuçları → [VNClassificationObservation]
            // Her observation: identifier (etiket) + confidence (güven)
            guard let observations = request.results as? [VNClassificationObservation],
                  let top = observations.first else {
                self?.setState(.failed(.noObservationsReturned))
                return
            }

            self?.handleObservation(top)
        }

        // Görüntüyü modelin beklediği boyuta ölçekle.
        // .centerCrop: Tabak genellikle merkezde → en uygun strateji.
        // Alternatif: .scaleFit (tüm görüntü, letterbox)
        request.imageCropAndScaleOption = .centerCrop

        // VNImageRequestHandler: Tek bir görüntü üzerinde istek çalıştırıcı
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])

        do {
            try handler.perform([request])
        } catch {
            isProcessing = false
            setState(.failed(.inferenceTimeout))
        }
    }

    // MARK: - Sonuç İşleme

    /// Vision gözlemini alır, post-processor'dan geçirir ve state'i günceller.
    private func handleObservation(_ observation: VNClassificationObservation) {
        let confidence = observation.confidence

        // Minimum güven eşiği kontrolü
        guard confidence >= minimumConfidenceThreshold else {
            // Eşiğin altındaysa → lowConfidence state, silently idle'a dön
            let dummyItem = postProcessor.buildFoodItem(from: observation)
            setState(.lowConfidence(dummyItem, confidence))
            return
        }

        // Post-processor: Ham observation → zenginleştirilmiş FoodItem
        let foodItem = postProcessor.buildFoodItem(from: observation)

        // Asenkron olarak kaydet (UI'ı bloke etme)
        Task { @MainActor in
            let service = FoodPersistenceService()
            await service.save(foodItem)
        }

        setState(.result(foodItem))
    }

    // MARK: - Mock Inference (Development Mode)

    /// Gerçek model olmadan, geliştirme sürecinde akışı test etmek için.
    /// Release build'de bu metod çağrılmamalı.
    private func performMockInference() {
        // Gerçekçi gecikme simülasyonu (model ~200-400ms alır)
        DispatchQueue.global().asyncAfter(deadline: .now() + Double.random(in: 0.2...0.4)) {
            [weak self] in
            defer { self?.isProcessing = false }
            guard let self else { return }

            let mockItems: [(String, Float)] = [
                ("pizza",        0.94),
                ("salad",        0.88),
                ("burger",       0.91),
                ("sushi",        0.85),
                ("chicken_rice", 0.79),
            ]

            let (label, confidence) = mockItems.randomElement()!

            // Mock observation → FoodItem dönüşümü
            let foodItem = FoodItem(
                id: UUID(),
                rawLabel: label,
                displayName: FoodLabelLocalizer.localize(label),
                confidence: confidence,
                nutrition: NutritionDatabase.localData[label] ?? .unknownFood(),
                capturedAt: Date()
            )

            Task { @MainActor in
                let service = FoodPersistenceService()
                await service.save(foodItem)
            }
            self.setState(.result(foodItem))

            #if DEBUG
            print("🤖 Mock inference: \(foodItem.displayName) (\(foodItem.confidencePercentage))")
            #endif
        }
    }
}

//
//  FoodRecognitionViewModel.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  AÇIKLAMA:
//  ViewModel, View ile Service arasındaki köprüdür.
//  View'a hiç iş mantığı yazılmaz — tüm mantık buradadır.
//
//  SORUMLULUKLAR:
//  1. CameraService'den gelen ham kareleri MLService'e iletir
//  2. ML sonuçlarını UI-ready state'e dönüştürür
//  3. Hata durumlarını kullanıcı dostu mesajlara çevirir
//  4. Throttle, debounce gibi performans optimizasyonları uygular
//  5. Combine subscription yaşam döngüsünü yönetir
//
//  NEDEN @MainActor?
//  @Published değişkenler UI'ı günceller. UI güncellemeleri
//  main thread'de yapılmalı. @MainActor bunu otomatik garanti eder.
//

import Foundation
import Combine
import AVFoundation
import UIKit

// MARK: - ViewModel State
/// UI'ın hangi durumda olduğunu tek bir enum ile temsil ediyoruz.
/// Bu yaklaşım "state explosion"ı önler — birden fazla boolean yerine
/// tek bir source of truth kullanırız.
enum RecognitionState: Equatable {
    case idle           // Kamera açık, analiz bekleniyor
    case analyzing      // ML işlemi devam ediyor
    case result(FoodItem)  // Başarılı sonuç
    case lowConfidence(FoodItem)  // Düşük güvenli sonuç
    case error(String)  // Hata mesajı

    static func == (lhs: RecognitionState, rhs: RecognitionState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.analyzing, .analyzing): return true
        case (.result(let a), .result(let b)): return a.id == b.id
        case (.lowConfidence(let a), .lowConfidence(let b)): return a.id == b.id
        case (.error(let a), .error(let b)): return a == b
        default: return false
        }
    }
}

// MARK: - FoodRecognitionViewModel
@MainActor
final class FoodRecognitionViewModel: ObservableObject {

    // MARK: - Published State (UI'ı Besleyen Değişkenler)

    /// Geçerli tanıma durumu. View bu değişkeni observe eder
    /// ve state'e göre farklı UI gösterir.
    @Published private(set) var recognitionState: RecognitionState = .idle

    /// Son başarılı tanıma sonucu. Sonuç ekranı ve geçmiş için.
    @Published private(set) var lastDetectedFood: FoodItem?

    /// Kamera izninin durumu. View buna göre izin isteme ekranı gösterir.
    @Published private(set) var hasCameraPermission: Bool = false

    /// Hata durumunda kullanıcıya gösterilecek mesaj.
    @Published private(set) var errorMessage: String?

    /// Analiz istatistikleri — "kaç kare analiz edildi" gibi bilgiler.
    @Published private(set) var sessionStats = SessionStats()

    // MARK: - Servisler (Dependency Injection)

    /// Protocol üzerinden tutulur → test sırasında mock inject edilebilir.
    private let cameraService: CameraServiceProtocol
    private let mlService: MLInferenceServiceProtocol
    private let persistenceService: FoodPersistenceService

    // MARK: - Combine Subscription Yönetimi

    /// Tüm subscription'ları burada biriktiririz.
    /// ViewModel deallocate olunca Set de deallocate olur → memory leak yok.
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init (Dependency Injection)

    init(
        cameraService: CameraServiceProtocol? = nil,
        mlService: MLInferenceServiceProtocol? = nil,
        persistenceService: FoodPersistenceService? = nil
    ) {
        self.cameraService = cameraService ?? CameraService()
        self.mlService = mlService ?? MLInferenceService()
        self.persistenceService = persistenceService ?? FoodPersistenceService()

        // Veri akış pipeline'ını kur
        setupFramePipeline()
    }

    // MARK: - Kamera Kontrol API'si (View bu metodları çağırır)

    /// Kamera iznini kontrol eder, varsa oturumu başlatır.
    func startCamera() {
        cameraService.requestCameraPermission { [weak self] granted in
            guard let self else { return }

            Task { @MainActor in
                self.hasCameraPermission = granted
                if granted {
                    self.cameraService.startSession()
                    self.recognitionState = .idle
                } else {
                    self.recognitionState = .error("Kamera erişimi reddedildi. Ayarlar'dan izin verin.")
                }
            }
        }
    }

    /// Kamera oturumunu durdurur. View kaybolunca çağrılmalı.
    func stopCamera() {
        cameraService.stopSession()
        recognitionState = .idle
    }

    /// AVPreviewLayer'ı döndürür. View bunu kendi layer'ına ekler.
    var previewLayer: AVCaptureVideoPreviewLayer {
        cameraService.previewLayer
    }

    // MARK: - Ana Veri Akış Pipeline'ı

    /// CameraService → MLService → State güncellemesi zincirini kurar.
    ///
    /// PIPELINE ŞEMASI:
    /// framePublisher (CameraService)
    ///   │
    ///   ├─ [receive on processingQueue]     ← Background'da ML çalışsın
    ///   │
    ///   ├─ flatMap → classify()             ← Her kareyi ML'ye gönder
    ///   │
    ///   ├─ receive on main                  ← UI güncellemesi main'de
    ///   │
    ///   └─ sink → updateState()             ← State'i güncelle
    ///
    private func setupFramePipeline() {

        cameraService.framePublisher
            // Background queue'da işle — main thread'i bloke etme
            .receive(on: DispatchQueue.global(qos: .userInitiated))

            // Her kareyi ML servisine gönder.
            // flatMap: Her frame → Publisher<FoodItem, Error> dönüşümü.
            // maxPublishers: .max(1) → Aynı anda sadece 1 ML işlemi çalışsın.
            // Bu, thread-safe inference garantisi sağlar.
            .flatMap(maxPublishers: .max(1)) { [weak self] sampleBuffer -> AnyPublisher<FoodItem, Never> in
                guard let self else { return Empty().eraseToAnyPublisher() }

                return self.mlService.classify(sampleBuffer: sampleBuffer)
                    .catch { [weak self] error -> Empty<FoodItem, Never> in
                        // ML hatası → State güncelle, publisher'ı bitirme
                        Task { @MainActor [weak self] in
                            self?.handleMLError(error)
                        }
                        return Empty()
                    }
                    .eraseToAnyPublisher()
            }

            // UI güncellemeleri main thread'de yapılmalı
            .receive(on: DispatchQueue.main)

            // Sonucu state'e yaz
            .sink { [weak self] foodItem in
                self?.handleSuccessfulDetection(foodItem)
            }
            .store(in: &cancellables)
    }

    // MARK: - Sonuç İşleme

    /// Başarılı ML çıkarımını state'e yazar.
    private func handleSuccessfulDetection(_ item: FoodItem) {
        lastDetectedFood = item
        sessionStats.incrementDetections()

        if item.isLowConfidence {
            recognitionState = .lowConfidence(item)
        } else {
            recognitionState = .result(item)
        }
    }

    /// ML hatasını kullanıcı dostu mesaja çevirir.
    private func handleMLError(_ error: MLInferenceError) {
        switch error {
        case .lowConfidence:
            // Düşük güven hatası sessiz geç — idle kalsın
            recognitionState = .idle

        case .modelNotFound:
            recognitionState = .error("AI modeli yüklenemedi. Uygulamayı yeniden başlatın.")

        case .pixelBufferConversionFailed:
            // Teknik hata — kullanıcıya sade mesaj
            recognitionState = .error("Kamera görüntüsü işlenemedi.")

        case .inferenceError(let msg):
            #if DEBUG
            recognitionState = .error("Debug: \(msg)")
            #else
            recognitionState = .error("Analiz başarısız. Lütfen tekrar deneyin.")
            #endif
        }
    }

    // MARK: - Kullanıcı Aksiyonları

    /// Kullanıcı "Yeniden Dene" butonuna bastı.
    func retryAnalysis() {
        recognitionState = .idle
        errorMessage = nil
    }

    /// Kullanıcı sonucu onayladı — günlüğe ekle.
    func confirmDetection(_ item: FoodItem) {
        print("✅ Kullanıcı onayladı: \(item.displayName)")
        sessionStats.incrementConfirmations()
        
        Task {
            // SwiftData'ya kaydet
            await persistenceService.save(item)
            await persistenceService.confirmRecord(id: item.id)
            
            // Apple Health'e yaz (izin verildiyse)
            do {
                try await HealthKitManager.shared.writeDietaryEnergy(
                    item.nutrition.calories,
                    mealName: item.displayName,
                    date: item.capturedAt
                )
            } catch {
                print("⚠️ HealthKit yazma hatası: \(error.localizedDescription)")
            }
            
            // Onaylandıktan sonra kamerayı sıfırla ve kartı kapat
            recognitionState = .idle
        }
    }

    /// Galeriden seçilen resmi analiz eder.
    func analyzePickedImage(_ image: UIImage) {
        recognitionState = .analyzing
        
        mlService.classify(image: image)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completion in
                if case .failure(let error) = completion {
                    self?.handleMLError(error)
                }
            } receiveValue: { [weak self] foodItem in
                self?.handleSuccessfulDetection(foodItem)
            }
            .store(in: &cancellables)
    }
}

// MARK: - SessionStats
/// Oturum istatistiklerini takip eden yardımcı struct.
/// Analiz sıklığı, onay oranı gibi metrikleri tutar.
struct SessionStats {
    private(set) var totalDetections: Int = 0
    private(set) var confirmedDetections: Int = 0

    var confirmationRate: Double {
        guard totalDetections > 0 else { return 0 }
        return Double(confirmedDetections) / Double(totalDetections)
    }

    mutating func incrementDetections() { totalDetections += 1 }
    mutating func incrementConfirmations() { confirmedDetections += 1 }
}

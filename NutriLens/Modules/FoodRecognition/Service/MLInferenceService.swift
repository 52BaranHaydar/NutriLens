//
//  MLInferenceService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//

//  AÇIKLAMA:
//  Bu servis, ham kamera karesini alıp CoreML modeline besler
//  ve sonucu FoodItem modeline dönüştürür.
//
//  VERİ AKIŞI:
//  CMSampleBuffer → CVPixelBuffer → VNImageRequest → MLModel
//  → VNClassificationObservation → FoodItem
//
//  NEDEN VISION FRAMEWORK?
//  Vision, CoreML üzerine oturur ve:
//    - Otomatik görüntü ön işleme (boyutlandırma, normalizasyon) yapar
//    - Multi-request pipeline kurulmasını sağlar (gelecekte face, depth vb. eklenebilir)
//    - GPU/Neural Engine kullanımını otomatik optimize eder
//

import Vision
import CoreML
import Combine
import UIKit

// MARK: - MLInferenceServiceProtocol
protocol MLInferenceServiceProtocol: AnyObject {
    func classify(sampleBuffer: CMSampleBuffer) -> AnyPublisher<FoodItem, MLInferenceError>
    func classify(image: UIImage) -> AnyPublisher<FoodItem, MLInferenceError>
}

// MARK: - MLInferenceError
/// ML işlemesi sırasında oluşabilecek hatalar.
/// Enum kullanmak, hata yönetimini tip-güvenli (type-safe) yapar.
enum MLInferenceError: Error, LocalizedError {
    case modelNotFound
    case pixelBufferConversionFailed
    case inferenceError(String)
    case lowConfidence(Float)

    var errorDescription: String? {
        switch self {
        case .modelNotFound:             return "ML modeli bulunamadı"
        case .pixelBufferConversionFailed: return "Görüntü dönüştürme hatası"
        case .inferenceError(let msg):   return "Çıkarım hatası: \(msg)"
        case .lowConfidence(let score):  return "Güven skoru çok düşük: \(score)"
        }
    }
}

// MARK: - MLInferenceService
final class MLInferenceService: MLInferenceServiceProtocol {

    // MARK: - ML Model

    /// Vision'ın CoreML wrapper'ı. Lazy yüklendiği için app başlarken
    /// belleği boşa kullanmaz — ilk çıkarım yapılınca yüklenir.
    ///
    /// NOT: FoodClassifier, PyTorch modelini CoreML'e (.mlmodel)
    /// dönüştürdükten sonra buraya import edilecek.
    /// Şu an için placeholder yapısı kuruyoruz.
    private lazy var visionModel: VNCoreMLModel? = {
        // PyTorch → ONNX → CoreML dönüşüm pipeline'ı Phase 2'de tamamlanacak.
        // Model yüklenene kadar Vision built-in sınıflandırıcıyı simüle ediyoruz.

        /*
         GERÇEK KULLANIM (model hazır olduğunda uncomment et):

         guard let mlModel = try? FoodClassifier(configuration: MLModelConfiguration()).model,
               let visionModel = try? VNCoreMLModel(for: mlModel) else {
             return nil
         }
         return visionModel
         */

        return nil  // Phase 2'de doldurulacak
    }()

    // MARK: - Besin Veritabanı

    /// Gıda sınıfı → besin değerleri eşleştirmesi.
    /// Phase 1'de offline dictionary kullanılır.
    /// Phase 2'de bu remote API'den çekilir.
    private let nutritionDatabase: [String: NutritionInfo] = NutritionDatabase.localData

    // MARK: - Throttle Kontrolü

    /// Son ML çıkarımının zamanı.
    /// Her kareyi işlemek yerine throttle uygularız: 1 saniyede 1 analiz.
    /// Bu, pil tüketimini ve ısınmayı dramatik şekilde azaltır.
    private var lastInferenceTime: Date = .distantPast
    private let inferenceInterval: TimeInterval = 0.8  // 800ms = ~1.25 fps

    // MARK: - Ana Çıkarım Metodu

    /// Gelen kamera karesini analiz eder.
    ///
    /// - Parameter sampleBuffer: AVFoundation'dan gelen ham video karesi
    /// - Returns: Publisher — başarıda FoodItem, hata durumunda MLInferenceError yayınlar
    ///
    /// Combine Future kullanılır çünkü Vision callback-based çalışır,
    /// biz bunu reaktif dünyaya çeviriyoruz.
    func classify(sampleBuffer: CMSampleBuffer) -> AnyPublisher<FoodItem, MLInferenceError> {

        // Throttle kontrolü — yeterince zaman geçmediyse işleme
        let now = Date()
        guard now.timeIntervalSince(lastInferenceTime) >= inferenceInterval else {
            return Empty().eraseToAnyPublisher()  // Boş publisher → subscriber'a hiçbir şey emit etmez
        }
        lastInferenceTime = now

        return Future<FoodItem, MLInferenceError> { [weak self] promise in
            guard let self else { return }

            // ADIM 1: CMSampleBuffer → CVPixelBuffer dönüşümü
            // Vision framework CVPixelBuffer bekler.
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                promise(.failure(.pixelBufferConversionFailed))
                return
            }

            // ADIM 2: Vision isteğini oluştur ve çalıştır
            self.performInference(on: pixelBuffer, promise: promise)

        }
        .eraseToAnyPublisher()
    }

    /// Seçilen bir fotoğrafı analiz eder.
    func classify(image: UIImage) -> AnyPublisher<FoodItem, MLInferenceError> {
        return Future<FoodItem, MLInferenceError> { [weak self] promise in
            guard let self else { return }

            guard let cgImage = image.cgImage else {
                promise(.failure(.pixelBufferConversionFailed))
                return
            }

            self.performInference(on: cgImage, promise: promise)
        }
        .eraseToAnyPublisher()
    }

    // MARK: - Vision Pipeline

    /// CVPixelBuffer üzerinde Vision isteğini çalıştırır.
    private func performInference(
        on pixelBuffer: CVPixelBuffer,
        promise: @escaping (Result<FoodItem, MLInferenceError>) -> Void
    ) {

        // Phase 2'de gerçek CoreML modeli kullanılacak.
        // Phase 1: Akışı test etmek için mock analiz yap.
        if visionModel == nil {
            performMockInference(promise: promise)
            return
        }

        // GERÇEK VISION İSTEĞİ (model hazır olduğunda aktif olacak)
        guard let model = visionModel else { return }

        let request = VNCoreMLRequest(model: model) { [weak self] request, error in
            if let error {
                promise(.failure(.inferenceError(error.localizedDescription)))
                return
            }

            // Vision sonuçlarını al ve en güvenli tahmine bak
            guard let observations = request.results as? [VNClassificationObservation],
                  let topResult = observations.first else {
                promise(.failure(.inferenceError("Sonuç alınamadı")))
                return
            }

            self?.buildFoodItem(from: topResult, promise: promise)
        }

        // cropAndScale: Görüntüyü model input boyutuna otomatik ölçekle.
        // .centerCrop → tabak genellikle merkezde olduğu için en uygun strateji.
        request.imageCropAndScaleOption = .centerCrop

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        do {
            try handler.perform([request])
        } catch {
            promise(.failure(.inferenceError(error.localizedDescription)))
        }
    }

    /// CGImage üzerinde Vision isteğini çalıştırır (galeriden seçilen fotolar için).
    private func performInference(
        on cgImage: CGImage,
        promise: @escaping (Result<FoodItem, MLInferenceError>) -> Void
    ) {
        if visionModel == nil {
            performMockInference(promise: promise)
            return
        }

        guard let model = visionModel else { return }

        let request = VNCoreMLRequest(model: model) { [weak self] request, error in
            if let error {
                promise(.failure(.inferenceError(error.localizedDescription)))
                return
            }

            guard let observations = request.results as? [VNClassificationObservation],
                  let topResult = observations.first else {
                promise(.failure(.inferenceError("Sonuç alınamadı")))
                return
            }

            self?.buildFoodItem(from: topResult, promise: promise)
        }

        request.imageCropAndScaleOption = .centerCrop

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            promise(.failure(.inferenceError(error.localizedDescription)))
        }
    }

    // MARK: - Sonuç İşleme

    /// Vision gözlemini FoodItem modeline dönüştürür.
    private func buildFoodItem(
        from observation: VNClassificationObservation,
        promise: @escaping (Result<FoodItem, MLInferenceError>) -> Void
    ) {
        // Minimum güven eşiği — 0.5 altını kabul etme
        guard observation.confidence >= 0.50 else {
            promise(.failure(.lowConfidence(observation.confidence)))
            return
        }

        let label = observation.identifier

        // Besin değerlerini offline veritabanından çek
        let nutrition = nutritionDatabase[label] ?? .unknownFood()

        let item = FoodItem(
            id: UUID(),
            rawLabel: label,
            displayName: FoodLabelLocalizer.localize(label),
            confidence: observation.confidence,
            nutrition: nutrition,
            capturedAt: Date()
        )

        promise(.success(item))
    }

    // MARK: - Mock Çıkarım (Phase 1)

    /// Gerçek model olmadan akışı test etmek için mock analiz.
    /// Rastgele bir gıda döndürür — UI ve ViewModel testleri için kullanılır.
    private func performMockInference(
        promise: @escaping (Result<FoodItem, MLInferenceError>) -> Void
    ) {
        // Gerçekçi gecikme simülasyonu — model ~200-400ms alır
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            let mockFoods = ["pizza", "salad", "burger", "sushi", "pasta"]
            let randomFood = mockFoods.randomElement() ?? "pizza"
            let confidence = Float.random(in: 0.72...0.97)

            let nutrition = NutritionDatabase.localData[randomFood] ?? .unknownFood()

            let item = FoodItem(
                id: UUID(),
                rawLabel: randomFood,
                displayName: FoodLabelLocalizer.localize(randomFood),
                confidence: confidence,
                nutrition: nutrition,
                capturedAt: Date()
            )

            promise(.success(item))
        }
    }
}

// MARK: - FoodLabelLocalizer
/// CoreML model etiketlerini (İngilizce) Türkçe isimlere çevirir.
/// Phase 2'de bu bir localization file'dan yüklenecek.
enum FoodLabelLocalizer {
    private static let labelMap: [String: String] = [
        "pizza":         "Pizza",
        "salad":         "Salata",
        "burger":        "Hamburger",
        "sushi":         "Sushi",
        "pasta":         "Makarna",
        "margherita_pizza": "Margarita Pizza",
        "chicken_rice":  "Tavuk Pilav",
        "baklava":       "Baklava",
        "kebab":         "Kebap",
    ]

    static func localize(_ label: String) -> String {
        labelMap[label] ?? label.replacingOccurrences(of: "_", with: " ").capitalized
    }
}

// MARK: - NutritionDatabase
/// Offline besin değerleri veritabanı.
/// 100gr başına değerler. Phase 2'de bu API'den gelecek.
enum NutritionDatabase {
    static let localData: [String: NutritionInfo] = [
        "pizza": NutritionInfo(calories: 266, protein: 11, carbohydrates: 33, fat: 10, fiber: 2.3, sugar: 3.6, source: .coreMLEstimate),
        "salad": NutritionInfo(calories: 15, protein: 1.3, carbohydrates: 2.9, fat: 0.2, fiber: 2.0, sugar: 1.5, source: .coreMLEstimate),
        "burger": NutritionInfo(calories: 295, protein: 17, carbohydrates: 24, fat: 14, fiber: 1.0, sugar: 5.0, source: .coreMLEstimate),
        "sushi": NutritionInfo(calories: 143, protein: 6.7, carbohydrates: 23, fat: 2.8, fiber: 0.5, sugar: 3.0, source: .coreMLEstimate),
        "pasta": NutritionInfo(calories: 158, protein: 5.8, carbohydrates: 31, fat: 0.9, fiber: 1.8, sugar: 0.6, source: .coreMLEstimate),
        "chicken_rice": NutritionInfo(calories: 190, protein: 18, carbohydrates: 22, fat: 4.0, fiber: 0.8, sugar: 0.2, source: .coreMLEstimate),
    ]
}

// MARK: - NutritionInfo Extension
extension NutritionInfo {
    /// Model sonucu veritabanında yoksa bu default değeri kullan.
    static func unknownFood() -> NutritionInfo {
        NutritionInfo(calories: 0, protein: 0, carbohydrates: 0, fat: 0, fiber: nil, sugar: nil, source: .coreMLEstimate)
    }
}

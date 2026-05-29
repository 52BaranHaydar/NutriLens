//
//  FoodAnalysisPostProcessor.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  Post-processing = "Modelin ham çıktısını anlamlı veriye çevirme"
//
//  CoreML/Vision şunu döner:
//    VNClassificationObservation(identifier: "pizza", confidence: 0.94)
//
//  Bu servis bunu şuna dönüştürür:
//    FoodItem(displayName: "Pizza", confidence: 0.94, nutrition: ...)
//
//  NEDEN AYRI BİR SINIF?
//  VisionManager inference'a odaklanmalı.
//  Veri dönüşümü ayrı bir sorumluluk → Single Responsibility Principle.
//  Ayrıca post-processing mantığı unit test edilmesi en kolay katman.
//

import Vision
import Foundation

// MARK: - FoodAnalysisPostProcessor
final class FoodAnalysisPostProcessor {

    // MARK: - Ana Dönüşüm Metodu

    /// VNClassificationObservation → FoodItem
    ///
    /// Bu metodun çağrıldığı yer: VisionManager.handleObservation()
    /// Bu metodun döndürdüğü şey: UI'a, CoreData'ya hazır FoodItem
    func buildFoodItem(from observation: VNClassificationObservation) -> FoodItem {
        let label      = observation.identifier
        let confidence = observation.confidence

        // ADIM 1: İngilizce model etiketini → Türkçe görünen isme çevir
        let displayName = FoodLabelLocalizer.localize(label)

        // ADIM 2: Offline besin veritabanından beslenme bilgisi çek
        // Phase 3'te bu satır API çağrısına dönüşecek.
        let nutrition = enrichWithNutrition(label: label)

        return FoodItem(
            id: UUID(),
            rawLabel: label,
            displayName: displayName,
            confidence: confidence,
            nutrition: nutrition,
            capturedAt: Date()
        )
    }

    // MARK: - Besin Zenginleştirme

    /// Model etiketi için besin değerini döner.
    /// Önce local veritabanına bakar.
    /// Bulamazsa "bilinmeyen gıda" placeholder döner.
    ///
    /// Phase 3 planı:
    ///   1. Local DB'de var mı? → Döndür.
    ///   2. Yoksa API'ye sor (Edamam, USDA FoodData) → Cache'le, döndür.
    ///   3. API de bilmiyorsa → Kullanıcıdan giriş iste.
    private func enrichWithNutrition(label: String) -> NutritionInfo {
        if let known = NutritionDatabase.localData[label] {
            return known
        }

        // Kategori bazlı yaklaşık değer — tamamen bilinmeyen gıdalar için
        return estimateByCategory(label: label)
    }

    /// Gıda etiketi içindeki anahtar kelimelere göre
    /// kaba kategori tahmini yapar.
    ///
    /// Örn: "chocolate_cake" → tatlı kategorisi → yüksek kalori tahmini
    private func estimateByCategory(label: String) -> NutritionInfo {
        let lower = label.lowercased()

        if lower.contains("salad") || lower.contains("vegetable") || lower.contains("green") {
            return NutritionInfo(calories: 50, protein: 2, carbohydrates: 8, fat: 1,
                                 fiber: 3, sugar: 4, source: .coreMLEstimate)
        }
        if lower.contains("meat") || lower.contains("chicken") || lower.contains("beef") {
            return NutritionInfo(calories: 220, protein: 26, carbohydrates: 0, fat: 12,
                                 fiber: 0, sugar: 0, source: .coreMLEstimate)
        }
        if lower.contains("cake") || lower.contains("dessert") || lower.contains("sweet") {
            return NutritionInfo(calories: 380, protein: 5, carbohydrates: 55, fat: 16,
                                 fiber: 1, sugar: 35, source: .coreMLEstimate)
        }

        // Hiçbir kategori uymadı → "Bilinmeyen"
        return .unknownFood()
    }

    // MARK: - Güven Skoru Analizi

    /// Birden fazla observation varsa, güven dağılımını analiz eder.
    /// En yüksek iki sonuç arasındaki fark küçükse → "belirsiz" sayılır.
    ///
    /// Örn: pizza %51 vs pasta %49 → belirsizlik yüksek → kullanıcıya sor
    func isAmbiguous(observations: [VNClassificationObservation]) -> Bool {
        guard observations.count >= 2 else { return false }
        let gap = observations[0].confidence - observations[1].confidence
        return gap < 0.15  // %15'ten az fark → belirsiz
    }

    /// Top-N sonuçları döndürür.
    /// UI'da "Bunlardan biri miydi?" seçeneği için kullanılır.
    func topAlternatives(
        from observations: [VNClassificationObservation],
        count: Int = 3
    ) -> [FoodItem] {
        Array(observations.prefix(count)).map { buildFoodItem(from: $0) }
    }
}

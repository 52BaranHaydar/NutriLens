//
//  FoodItem.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  Bu dosya uygulamanın temel veri modelini tanımlar.
//  CoreML modelinden gelen ham sonuçları, anlamlı bir
//  Swift struct'ına dönüştürür. Codable uyumu sayesinde
//  bu modeli JSON'a serialize edip API'ye gönderebiliriz.
//

import Foundation

// MARK: - FoodItem
/// Kameradan tanınan bir gıda öğesini temsil eden ana model.
/// CoreML çıktısı → bu struct → ViewModel → View akışını izler.
struct FoodItem: Identifiable, Codable, Equatable {

    /// Her gıda tanıma sonucuna benzersiz bir ID atanır.
    /// Tablo/liste görünümlerinde diffing için kullanılır.
    let id: UUID

    /// CoreML modelinin döndürdüğü ham sınıf adı.
    /// Örn: "pizza", "elma", "tavuk_pilav"
    let rawLabel: String

    /// Kullanıcıya gösterilecek, okunabilir Türkçe isim.
    /// rawLabel → localization map üzerinden dönüştürülür.
    let displayName: String

    /// Modelin bu tahmine olan güven skoru. 0.0 – 1.0 arası.
    /// 0.70 altı tahminler "düşük güven" olarak işaretlenir.
    let confidence: Float

    /// Bu gıda öğesine ait besin değerleri.
    /// Ayrı bir struct olarak tutulur çünkü ayrı bir API
    /// endpoint'inden zenginleştirilebilir (Phase 2).
    let nutrition: NutritionInfo

    /// Kameradan yakalanan kare zaman damgası.
    /// Aynı öğünde tekrar tanıma yaparken deduplicate için kullanılır.
    let capturedAt: Date

    // MARK: - Computed Properties

    /// Güven skorunu yüzde formatında string olarak döner.
    /// View katmanı bu hesaplamayı yapmamalı → ViewModel/Model sorumluluğu.
    var confidencePercentage: String {
        String(format: "%.0f%%", confidence * 100)
    }

    /// Düşük güven eşiği. Bu değerin altındaki sonuçlar
    /// UI'da "Emin değilim, doğrular mısın?" badge'i gösterir.
    var isLowConfidence: Bool {
        confidence < 0.70
    }
}

// MARK: - Factory / Mock
extension FoodItem {
    /// Geliştirme ve SwiftUI Preview'lar için mock veri üretici.
    /// Production build'lerde asla çağrılmaz.
    static func mock() -> FoodItem {
        FoodItem(
            id: UUID(),
            rawLabel: "margherita_pizza",
            displayName: "Margarita Pizza",
            confidence: 0.94,
            nutrition: .mock(),
            capturedAt: Date()
        )
    }
}

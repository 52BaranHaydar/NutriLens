//
//  NutritionInfo.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  Besin değerlerini FoodItem'dan ayırarak tutuyoruz.
//  Bunun sebebi: Besin verileri farklı bir kaynaktan gelebilir
//  (offline CoreML tablosu, uzak API, kullanıcı düzenlemesi).
//  Single Responsibility Principle — her struct tek iş yapar.
//

import Foundation

// MARK: - NutritionInfo
/// Bir porsiyona ait makro besin değerlerini tutar.
/// Değerler 100gr referans alınarak normalize edilir;
/// porsiyon hesabı ViewModel katmanında yapılır.
struct NutritionInfo: Codable, Equatable {

    // MARK: - Ana Besin Değerleri (100gr başına)

    /// Kalori — kcal cinsinden.
    let calories: Double

    /// Protein — gram cinsinden.
    let protein: Double

    /// Karbonhidrat — gram cinsinden.
    let carbohydrates: Double

    /// Yağ — gram cinsinden.
    let fat: Double

    /// Lif — gram cinsinden. (İsteğe bağlı — bazı modeller tahmin etmeyebilir)
    let fiber: Double?

    /// Şeker — gram cinsinden. (İsteğe bağlı)
    let sugar: Double?

    // MARK: - Kaynak & Güvenilirlik

    /// Besin verisinin nereden geldiğini belirtir.
    /// CoreML offline tahmini mi? Uzak veritabanı mı? Kullanıcı girişi mi?
    let source: NutritionSource

    // MARK: - Computed Properties

    /// Makroları güzel formatlı bir özet string'e çevirir.
    /// Notification, widget veya accessibility label için kullanılır.
    var summary: String {
        String(format: "%.0f kcal | %.1fg Protein | %.1fg Karb | %.1fg Yağ",
               calories, protein, carbohydrates, fat)
    }

    /// Toplam makro gramajı — pasta grafik gibi görselleştirmeler için.
    var totalMacroGrams: Double {
        protein + carbohydrates + fat
    }

    /// Protein yüzdesi (makrolardan). Sağlıklılık skoru hesabında kullanılır.
    var proteinPercentage: Double {
        guard totalMacroGrams > 0 else { return 0 }
        return (protein / totalMacroGrams) * 100
    }
}

// MARK: - NutritionSource
/// Besin verisinin kaynağını enum ile kodlarız.
/// Bu sayede UI'da "Tahmin" veya "Doğrulandı" rozeti gösterilebilir.
enum NutritionSource: String, Codable {
    case coreMLEstimate = "CoreML Tahmini"
    case remoteDatabase = "Veritabanı"
    case userEdited     = "Kullanıcı Düzenlemesi"
}

// MARK: - Factory / Mock
extension NutritionInfo {
    static func mock() -> NutritionInfo {
        NutritionInfo(
            calories: 266,
            protein: 11.0,
            carbohydrates: 33.0,
            fat: 10.0,
            fiber: 2.3,
            sugar: 3.6,
            source: .coreMLEstimate
        )
    }
}

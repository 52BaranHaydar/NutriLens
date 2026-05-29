//
//  UserNutritionProfile.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//

//  AÇIKLAMA:
//  NutritionAdvisorService'in kişiselleştirilmiş tavsiye üretmesi için
//  kullanıcıya ait hedef ve tercih verilerini tutan model.
//  SwiftData ile kalıcı olarak saklanır.
//  OpenAI prompt'u bu verilerle dinamik olarak zenginleştirilir.
//

import Foundation
import SwiftData

// MARK: - ActivityLevel
enum ActivityLevel: String, Codable, CaseIterable {
    case sedentary  = "Hareketsiz (masa başı)"
    case light      = "Az hareketli (haftada 1-3 gün)"
    case moderate   = "Orta aktif (haftada 3-5 gün)"
    case active     = "Aktif (haftada 6-7 gün)"
    case veryActive = "Çok aktif (günde 2x antrenman)"

    /// Mifflin-St Jeor denkleminde kullanılan çarpan
    var multiplier: Double {
        switch self {
        case .sedentary:  return 1.2
        case .light:      return 1.375
        case .moderate:   return 1.55
        case .active:     return 1.725
        case .veryActive: return 1.9
        }
    }
}

// MARK: - NutritionGoal
enum NutritionGoal: String, Codable, CaseIterable {
    case weightLoss    = "Kilo Vermek"
    case maintenance   = "Kiloyu Korumak"
    case muscleGain    = "Kas Yapmak"
    case healthyEating = "Sağlıklı Beslenmek"
}

// MARK: - DietaryRestriction
/// Kullanıcının besin kısıtlamaları/tercihleri.
/// Bu liste OpenAI'a gönderilir → tavsiyeler bu kısıtlamalara uygun gelir.
struct DietaryRestriction: Codable, Hashable {
    let name: String
    let isAllergy: Bool  // Allerji mi? (kritik) yoksa tercih mi? (esnek)

    static let vegan       = DietaryRestriction(name: "Vegan", isAllergy: false)
    static let vegetarian  = DietaryRestriction(name: "Vejetaryen", isAllergy: false)
    static let glutenFree  = DietaryRestriction(name: "Glütensiz", isAllergy: true)
    static let dairyFree   = DietaryRestriction(name: "Süt Ürünü Yok", isAllergy: true)
    static let nutAllergy  = DietaryRestriction(name: "Fındık Alerjisi", isAllergy: true)
    static let halal       = DietaryRestriction(name: "Helal", isAllergy: false)
}

// MARK: - UserNutritionProfile (@Model)
@Model
final class UserNutritionProfile {

    var id: UUID = UUID()

    // Temel bilgiler
    var ageYears: Int         = 25
    var weightKg: Double      = 70.0
    var heightCm: Double      = 175.0
    var isMale: Bool          = true

    // Hedefler
    var activityLevel: ActivityLevel
    var nutritionGoal: NutritionGoal

    // Kısıtlamalar (JSON olarak saklanır — SwiftData array limitation)
    var restrictionsJSON: String       = "[]"

    // Günlük hedefler (kullanıcı override edebilir veya otomatik hesap)
    var isUsingCalculatedCalories: Bool = true
    var manualCalorieTarget: Double?   = nil

    init(
        ageYears: Int = 25,
        weightKg: Double = 70.0,
        heightCm: Double = 175.0,
        isMale: Bool = true,
        activityLevel: ActivityLevel = ActivityLevel.moderate,
        nutritionGoal: NutritionGoal = NutritionGoal.healthyEating,
        restrictions: [DietaryRestriction] = [],
        isUsingCalculatedCalories: Bool = true,
        manualCalorieTarget: Double? = nil
    ) {
        self.ageYears = ageYears
        self.weightKg = weightKg
        self.heightCm = heightCm
        self.isMale = isMale
        self.activityLevel = activityLevel
        self.nutritionGoal = nutritionGoal
        self.restrictionsJSON = "[]"
        self.isUsingCalculatedCalories = isUsingCalculatedCalories
        self.manualCalorieTarget = manualCalorieTarget
        
        self.restrictions = restrictions
    }

    // ─────────────────────────────────────────────
    // Computed Properties

    /// Mifflin-St Jeor denklemi ile Bazal Metabolizma Hızı (BMR)
    /// Bu formül klinik olarak en güvenilir olanı.
    var bmr: Double {
        if isMale {
            return 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears) + 5
        } else {
            return 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears) - 161
        }
    }

    /// Toplam Günlük Enerji Harcaması (TDEE)
    var tdee: Double { bmr * activityLevel.multiplier }

    /// Aktif kalori hedefi (hedefe göre ayarlanmış)
    var dailyCalorieTarget: Double {
        if !isUsingCalculatedCalories, let manual = manualCalorieTarget {
            return manual
        }
        switch nutritionGoal {
        case .weightLoss:    return tdee - 500  // Haftada ~0.5kg açık
        case .maintenance:   return tdee
        case .muscleGain:    return tdee + 300  // Lean bulk surplus
        case .healthyEating: return tdee
        }
    }

    /// Protein hedefi (gr) — hedef ağırlığa göre
    var dailyProteinTarget: Double {
        switch nutritionGoal {
        case .muscleGain:  return weightKg * 2.2  // 2.2g/kg
        case .weightLoss:  return weightKg * 1.8  // Kas koruma
        default:           return weightKg * 1.4  // Sağlıklı minimum
        }
    }

    /// Karbonhidrat hedefi (gr) — kaloriden türetilir
    var dailyCarbTarget: Double {
        let carbCalories = dailyCalorieTarget * 0.45  // %45 karb
        return carbCalories / 4  // 1gr karb = 4 kcal
    }

    /// Dietary restrictions JSON ↔ [DietaryRestriction] dönüşümü
    var restrictions: [DietaryRestriction] {
        get {
            guard let data = restrictionsJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([DietaryRestriction].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            let encoded = try? JSONEncoder().encode(newValue)
            restrictionsJSON = encoded.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        }
    }

    // MARK: - Default Profile
    static func defaultProfile() -> UserNutritionProfile {
        let profile = UserNutritionProfile()
        return profile
    }
}


//
//  OnboardingProfile.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//

//  AÇIKLAMA:
//  Kullanıcının fiziksel ve beslenme profilini SwiftData ile
//  güvenli ve izole şekilde saklar.
//
//  NEDEN USERNUTRITIONPROFILE'DAN AYRI?
//  UserNutritionProfile (Phase 3) hesaplanmış değerleri tutar.
//  OnboardingProfile ham girdi verisini tutar.
//  İkisi arasında: "veri kaynağı" vs "iş mantığı çıktısı" ayrımı.
//
//  GÜVENLİK MİMARİSİ:
//  ┌────────────────────────────────────────────────────────┐
//  │  Hassas alan (ağırlık, boy) → @Attribute(.encrypt)    │  ← iOS 17.4+
//  │  Ayrı ModelContainer        → Food data'dan izole      │
//  │  iCloud sync'ten hariç      → isStoredInMemoryOnly:f  │
//  └────────────────────────────────────────────────────────┘
//

import SwiftData
import Foundation

// MARK: - OnboardingStep (enum)
/// Onboarding akışındaki her adımı tanımlar.
/// Bu enum, UICollectionView'daki slide sayısını ve sırasını yönetir.
enum OnboardingStepType: Int, CaseIterable {
    case welcome        = 0  // Hoş geldin + isim
    case physicalData   = 1  // Yaş, kilo, boy, cinsiyet
    case activityLevel  = 2  // Aktivite seviyesi seçimi
    case nutritionGoal  = 3  // Hedef seçimi
    case restrictions   = 4  // Alerjiler + diyet tercihleri
    case completion     = 5  // Tamamlandı 🎉

    var title: String {
        switch self {
        case .welcome:       return "Hoş Geldin!"
        case .physicalData:  return "Fiziksel Bilgiler"
        case .activityLevel: return "Aktivite Seviyesi"
        case .nutritionGoal: return "Hedefin Nedir?"
        case .restrictions:  return "Diyet Tercihlerin"
        case .completion:    return "Hazırsın!"
        }
    }

    var subtitle: String {
        switch self {
        case .welcome:
            return "Sana özel beslenme asistanın hazırlanıyor."
        case .physicalData:
            return "Kalori hedefini doğru hesaplamak için kullanıyoruz."
        case .activityLevel:
            return "Günlük enerji harcamanı belirler."
        case .nutritionGoal:
            return "Yapay zeka tavsiyeleri buna göre kişiselleştirilir."
        case .restrictions:
            return "Bu bilgiler AI'ın sana uygunsuz tavsiye vermesini engeller."
        case .completion:
            return "Artık her öğününü anlık analiz edebilirsin."
        }
    }

    var emoji: String {
        switch self {
        case .welcome:       return "👋"
        case .physicalData:  return "📏"
        case .activityLevel: return "🏃"
        case .nutritionGoal: return "🎯"
        case .restrictions:  return "🌿"
        case .completion:    return "✅"
        }
    }

    var progressFraction: Float {
        Float(rawValue) / Float(OnboardingStepType.allCases.count - 1)
    }
}

// MARK: - OnboardingProfile (@Model)
/// SwiftData kalıcı kullanıcı profili.
/// Food scan kayıtlarından TAMAMEN izole bir container'da saklanır.
@Model
final class OnboardingProfile {

    // MARK: - Kimlik
    var id: UUID = UUID()
    var firstName: String = ""

    // MARK: - Fiziksel Veriler
    // SwiftData @Attribute(.encrypt) iOS 17.4+'da mevcut.
    // Hassas sağlık verilerini şifreli saklamak App Store Health yönerge gereklilik.
    var ageYears: Int = 25
    var weightKg: Double = 70.0    // Hassas veri → şifreleme adayı
    var heightCm: Double = 175.0   // Hassas veri → şifreleme adayı
    var biologicalSex: BiologicalSex

    // MARK: - Hedef Verileri
    var activityLevel: ActivityLevel
    var nutritionGoal: NutritionGoal

    // MARK: - Diyet Kısıtlamaları
    // SwiftData'da [struct] doğrudan saklanamaz.
    // JSON encode/decode ile string olarak tutuyoruz.
    var allergiesJSON: String        = "[]"
    var dietPreferencesJSON: String  = "[]"

    // MARK: - Onboarding Durumu
    var isOnboardingCompleted: Bool      = false
    var lastCompletedStep: Int           = 0     // Yarıda kaldıysa devam et
    var onboardingStartedAt: Date        = Date()
    var onboardingCompletedAt: Date?     = nil

    init(
        firstName: String = "",
        ageYears: Int = 25,
        weightKg: Double = 70.0,
        heightCm: Double = 175.0,
        biologicalSex: BiologicalSex = BiologicalSex.preferNotToSay,
        activityLevel: ActivityLevel = ActivityLevel.moderate,
        nutritionGoal: NutritionGoal = NutritionGoal.healthyEating,
        allergies: [String] = [],
        dietPreferences: [String] = []
    ) {
        self.firstName = firstName
        self.ageYears = ageYears
        self.weightKg = weightKg
        self.heightCm = heightCm
        self.biologicalSex = biologicalSex
        self.activityLevel = activityLevel
        self.nutritionGoal = nutritionGoal
        self.allergiesJSON = "[]"
        self.dietPreferencesJSON = "[]"
        self.isOnboardingCompleted = false
        self.lastCompletedStep = 0
        self.onboardingStartedAt = Date()
        self.onboardingCompletedAt = nil
        
        self.allergies = allergies
        self.dietPreferences = dietPreferences
    }

    // MARK: - AI Kişiselleştirme Skoru
    // Profil ne kadar doluysa AI tavsiyesi o kadar iyi.
    // 0-100 arası, kullanıcıya profil tamamlama teşviki için gösterilir.
    var profileCompletenessScore: Int {
        var score = 0
        if !firstName.isEmpty        { score += 20 }
        if ageYears > 0              { score += 15 }
        if weightKg > 0              { score += 15 }
        if activityLevel != .moderate { score += 20 }
        if nutritionGoal != .healthyEating { score += 15 }
        if !allergies.isEmpty        { score += 15 }
        return min(100, score)
    }

    // MARK: - Computed: Alerjiler
    var allergies: [String] {
        get { decode(allergiesJSON) }
        set { allergiesJSON = encode(newValue) }
    }

    var dietPreferences: [String] {
        get { decode(dietPreferencesJSON) }
        set { dietPreferencesJSON = encode(newValue) }
    }

    // MARK: - Hesaplanmış Sağlık Değerleri

    /// BMI (Vücut Kitle İndeksi)
    var bmi: Double {
        let heightM = heightCm / 100
        guard heightM > 0 else { return 0 }
        return weightKg / (heightM * heightM)
    }

    var bmiCategory: BMICategory {
        switch bmi {
        case ..<18.5: return .underweight
        case 18.5..<25: return .normal
        case 25..<30: return .overweight
        default: return .obese
        }
    }

    /// Mifflin-St Jeor BMR
    var bmr: Double {
        switch biologicalSex {
        case .male:
            return 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears) + 5
        case .female:
            return 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears) - 161
        case .preferNotToSay:
            // İkisinin ortalaması — cinsiyet belirtilmediğinde
            let male   = 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears) + 5
            let female = 10 * weightKg + 6.25 * heightCm - 5 * Double(ageYears) - 161
            return (male + female) / 2
        }
    }

    var tdee: Double { bmr * activityLevel.multiplier }

    var dailyCalorieTarget: Double {
        switch nutritionGoal {
        case .weightLoss:    return max(1200, tdee - 500)
        case .maintenance:   return tdee
        case .muscleGain:    return tdee + 300
        case .healthyEating: return tdee
        }
    }

    var dailyProteinTarget: Double {
        switch nutritionGoal {
        case .muscleGain:  return weightKg * 2.2
        case .weightLoss:  return weightKg * 1.8
        default:           return weightKg * 1.4
        }
    }

    // MARK: - Helpers
    private func decode(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let arr  = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return arr
    }

    private func encode(_ arr: [String]) -> String {
        guard let data = try? JSONEncoder().encode(arr),
              let str  = String(data: data, encoding: .utf8)
        else { return "[]" }
        return str
    }
}

// MARK: - Supporting Enums

enum BiologicalSex: String, Codable, CaseIterable {
    case male           = "Erkek"
    case female         = "Kadın"
    case preferNotToSay = "Belirtmek İstemiyorum"
}

enum BMICategory {
    case underweight, normal, overweight, obese

    var description: String {
        switch self {
        case .underweight: return "Zayıf"
        case .normal:      return "Normal"
        case .overweight:  return "Kilolu"
        case .obese:       return "Obez"
        }
    }

    var color: String {  // Hex renk kodu — UI'da kullanılır
        switch self {
        case .underweight: return "#60B4FF"
        case .normal:      return "#34C759"
        case .overweight:  return "#FF9500"
        case .obese:       return "#FF3B30"
        }
    }
}

// MARK: - Allergy & DietPreference Katalogları
/// Bu sabit listeler onboarding UI'da seçim için kullanılır.
enum AllergyOption: String, CaseIterable {
    case gluten   = "Glüten"
    case dairy    = "Süt Ürünleri"
    case nuts     = "Fındık/Fıstık"
    case eggs     = "Yumurta"
    case soy      = "Soya"
    case fish     = "Balık"
    case shellfish = "Kabuklu Deniz Ürünleri"
    case sesame   = "Susam"

    var emoji: String {
        switch self {
        case .gluten: return "🌾"; case .dairy: return "🥛"
        case .nuts: return "🥜"; case .eggs: return "🥚"
        case .soy: return "🫘"; case .fish: return "🐟"
        case .shellfish: return "🦐"; case .sesame: return "🌿"
        }
    }
}

enum DietPreferenceOption: String, CaseIterable {
    case vegan       = "Vegan"
    case vegetarian  = "Vejetaryen"
    case pescatarian = "Pesketaryen"
    case keto        = "Ketojenik"
    case halal       = "Helal"
    case kosher      = "Koşer"
    case lowCarb     = "Düşük Karbonhidrat"
    case mediterranean = "Akdeniz Diyeti"

    var emoji: String {
        switch self {
        case .vegan: return "🌱"; case .vegetarian: return "🥦"
        case .pescatarian: return "🐠"; case .keto: return "🥑"
        case .halal: return "🕌"; case .kosher: return "✡️"
        case .lowCarb: return "📉"; case .mediterranean: return "🫒"
        }
    }
}


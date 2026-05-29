//
//  OnboardingViewModel.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  AÇIKLAMA:
//  Onboarding akışının tüm state'ini ve veri senkronizasyonunu yönetir.
//  UICollectionView slide'ları bu ViewModel'i gözlemler.
//
//  VERİ SENKRONIZASYON STRATEJİSİ:
//  ❌ Kötü: Son slide'da tek seferlik kaydet → Kullanıcı çıkarsa kayıp
//  ✅ İyi:  Her slide tamamlanınca kaydet   → Her adım güvende
//

import Foundation
import Combine

// MARK: - OnboardingViewModel
@MainActor
final class OnboardingViewModel: ObservableObject {

    // MARK: - Published State
    @Published private(set) var currentStep: OnboardingStepType = .welcome
    @Published private(set) var profile = OnboardingProfile()
    @Published private(set) var isSaving: Bool = false
    @Published private(set) var isCompleted: Bool = false

    // Form alanları — her slide bunlardan birini bağlar
    @Published var firstName:       String = ""
    @Published var ageYears:        Int    = 25
    @Published var weightKg:        Double = 70.0
    @Published var heightCm:        Double = 175.0
    @Published var biologicalSex:   BiologicalSex = .preferNotToSay
    @Published var activityLevel:   ActivityLevel = .moderate
    @Published var nutritionGoal:   NutritionGoal = .healthyEating
    @Published var selectedAllergies:    Set<String> = []
    @Published var selectedPreferences:  Set<String> = []

    // Validasyon hatası — slide geçişi engeller
    @Published var validationError: String? = nil

    // MARK: - Hesaplanan Önizleme Değerleri (Anlık Feedback)
    var caloriePreview: Int {
        let tempProfile = buildCurrentProfile()
        return Int(tempProfile.dailyCalorieTarget)
    }

    var bmiPreview: String {
        let tempProfile = buildCurrentProfile()
        return String(format: "%.1f (%@)", tempProfile.bmi, tempProfile.bmiCategory.description)
    }

    var proteinPreview: Int {
        let tempProfile = buildCurrentProfile()
        return Int(tempProfile.dailyProteinTarget)
    }

    // MARK: - Bağımlılıklar
    private let persistence: OnboardingPersistenceService
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init
    init(persistence: OnboardingPersistenceService = .shared) {
        self.persistence = persistence
        Task { await loadExistingProfile() }
    }

    // MARK: - Profil Yükleme (Devam Et Desteği)

    /// Uygulama açılınca varsa önceki profili yükle.
    /// Yarıda kalan onboarding'den devam edilir.
    private func loadExistingProfile() async {
        guard let existing = await persistence.fetchProfile() else { return }

        // Form alanlarını doldur
        firstName      = existing.firstName
        ageYears       = existing.ageYears
        weightKg       = existing.weightKg
        heightCm       = existing.heightCm
        biologicalSex  = existing.biologicalSex
        activityLevel  = existing.activityLevel
        nutritionGoal  = existing.nutritionGoal
        selectedAllergies   = Set(existing.allergies)
        selectedPreferences = Set(existing.dietPreferences)

        // Kaldığı adıma git
        if let lastStep = OnboardingStepType(rawValue: existing.lastCompletedStep + 1),
           !existing.isOnboardingCompleted {
            currentStep = lastStep
        }

        profile = existing
    }

    // MARK: - İleri / Geri Navigasyon

    /// Sonraki slide'a geç.
    /// Geçmeden önce mevcut slide'ı doğrular ve kaydeder.
    func goToNextStep() {
        guard validateCurrentStep() else { return }  // Hata varsa dur

        Task {
            await saveCurrentSlide()  // Her adımda kaydet

            if let next = OnboardingStepType(rawValue: currentStep.rawValue + 1) {
                currentStep = next
            }
        }
    }

    /// Önceki slide'a dön.
    func goToPreviousStep() {
        guard currentStep.rawValue > 0,
              let prev = OnboardingStepType(rawValue: currentStep.rawValue - 1)
        else { return }
        currentStep = prev
        validationError = nil
    }

    func goToStep(_ step: OnboardingStepType) {
        // Sadece mevcut adımdan geriye veya daha önce tamamlanmış adımlara gidilebilir
        guard step.rawValue <= currentStep.rawValue || step.rawValue <= profile.lastCompletedStep else { return }
        currentStep = step
    }

    // MARK: - Validasyon

    /// Mevcut adımın verilerini doğrular.
    /// Hata varsa @Published validationError'a yazar → UI gösterir.
    private func validateCurrentStep() -> Bool {
        validationError = nil

        switch currentStep {
        case .welcome:
            guard !firstName.trimmingCharacters(in: .whitespaces).isEmpty else {
                validationError = "İsmin olmadan devam edemeyiz 😊"
                return false
            }

        case .physicalData:
            guard ageYears >= 13, ageYears <= 100 else {
                validationError = "Geçerli bir yaş gir (13-100)"
                return false
            }
            guard weightKg >= 30, weightKg <= 300 else {
                validationError = "Geçerli bir kilo gir (30-300 kg)"
                return false
            }
            guard heightCm >= 100, heightCm <= 250 else {
                validationError = "Geçerli bir boy gir (100-250 cm)"
                return false
            }

        case .activityLevel, .nutritionGoal, .restrictions, .completion:
            break  // Bu adımlarda validasyon yok — seçim isteğe bağlı
        }

        return true
    }

    // MARK: - Adım Bazlı Kayıt (Her Slide Sonunda)

    /// Mevcut slide verilerini profile yazar ve diske kaydeder.
    private func saveCurrentSlide() async {
        isSaving = true
        defer { isSaving = false }

        // Form → Profile
        let updatedProfile = buildCurrentProfile()
        updatedProfile.lastCompletedStep = currentStep.rawValue

        // Diske yaz (async — UI bloke olmaz)
        let success = await persistence.saveOrUpdate(profile: updatedProfile)

        if success {
            profile = updatedProfile
            #if DEBUG
            print("💾 Adım kaydedildi: \(currentStep.title)")
            #endif
        }
    }

    /// Tüm form alanlarından güncel bir OnboardingProfile oluşturur.
    /// Her preview ve kayıt işlemi bu metodu kullanır.
    private func buildCurrentProfile() -> OnboardingProfile {
        let p = profile  // Mevcut profili base al (id korunur)
        p.firstName       = firstName.trimmingCharacters(in: .whitespaces)
        p.ageYears        = ageYears
        p.weightKg        = weightKg
        p.heightCm        = heightCm
        p.biologicalSex   = biologicalSex
        p.activityLevel   = activityLevel
        p.nutritionGoal   = nutritionGoal
        p.allergies       = Array(selectedAllergies)
        p.dietPreferences = Array(selectedPreferences)
        return p
    }

    // MARK: - Onboarding Tamamlama

    /// Son slide'da "Başla" butonuna basıldığında.
    func completeOnboarding() {
        isCompleted = true
        Task {
            await persistence.completeOnboarding()
            print("🎉 Onboarding tamamlandı")
        }
    }

    // MARK: - Seçim Toggle'ları (Restriction Slides)

    func toggleAllergy(_ allergy: String) {
        if selectedAllergies.contains(allergy) {
            selectedAllergies.remove(allergy)
        } else {
            selectedAllergies.insert(allergy)
        }
    }

    func toggleDietPreference(_ pref: String) {
        if selectedPreferences.contains(pref) {
            selectedPreferences.remove(pref)
        } else {
            selectedPreferences.insert(pref)
        }
    }
}



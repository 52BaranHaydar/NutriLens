//
//  OnboardingPersistenceService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//




//  AÇIKLAMA:
//  OnboardingProfile verisini FoodScanRecord'dan TAMAMEN bağımsız
//  bir SwiftData container'ında yönetir.
//
//  İZOLASYON STRATEJİSİ:
//  ┌────────────────────────────────────────────────────────────┐
//  │  FoodDB.sqlite      → Yemek taramaları (FoodScanRecord)  │
//  │  ProfileDB.sqlite   → Kullanıcı profili (OnboardingProfile)│
//  └────────────────────────────────────────────────────────────┘
//
//  NEDEN İZOLE?
//  1. Güvenlik: Profil verisi ayrı dosyada → farklı backup politikası
//  2. Migration: Profil şeması değişirse food data etkilenmez
//  3. Temizlik: Kullanıcı hesap silerken sadece profil DB silinir
//  4. Test: Mock profil inject etmek kolaylaşır
//

import SwiftData
import Foundation

// MARK: - OnboardingPersistenceService
@MainActor
final class OnboardingPersistenceService {

    // MARK: - Singleton
    static let shared = OnboardingPersistenceService()
    private init() { setupContainer() }

    // MARK: - SwiftData Container (İzole)
    private var modelContainer: ModelContainer?
    private var modelContext: ModelContext?

    // Profil veritabanının ayrı URL'i
    private let profileDBURL: URL = {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in:  .userDomainMask
        )[0]
        // App Support/NutriLens/profile.sqlite (Documents değil → backup dışı)
        let appDir = appSupport.appendingPathComponent("NutriLens", isDirectory: true)
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        return appDir.appendingPathComponent("profile.sqlite")
    }()

    // MARK: - Kurulum

    private func setupContainer() {
        do {
            let schema = Schema([OnboardingProfile.self])

            // İzole storage konfigürasyonu
            let config = ModelConfiguration(
                "ProfileStore",                 // İsimlendirilmiş store — bağımsız
                schema: schema,
                url: profileDBURL,              // Özel URL → food DB ile çakışmaz
                allowsSave: true,
                cloudKitDatabase: .none         // iCloud sync yok — sağlık verisi gizliliği
            )

            modelContainer = try ModelContainer(for: schema, configurations: config)
            modelContext   = modelContainer.map { ModelContext($0) }
            print("✅ Profil DB hazır: \(profileDBURL.lastPathComponent)")

        } catch {
            print("❌ Profil DB kurulum hatası: \(error)")
            // Fallback: in-memory (veri kaybolur ama app çökmez)
            modelContainer = try? ModelContainer(
                for: OnboardingProfile.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            modelContext = modelContainer.map { ModelContext($0) }
        }
    }

    // MARK: - Profil CRUD

    /// Aktif kullanıcı profilini getirir.
    /// İlk açılışta nil döner → onboarding başlatılır.
    func fetchProfile() async -> OnboardingProfile? {
        guard let context = modelContext else { return nil }

        let descriptor = FetchDescriptor<OnboardingProfile>(
            sortBy: [SortDescriptor(\.onboardingStartedAt, order: .reverse)]
        )

        return try? context.fetch(descriptor).first
    }

    /// Onboarding tamamlanmış mı? App Router bunu kontrol eder.
    func isOnboardingCompleted() async -> Bool {
        let profile = await fetchProfile()
        return profile?.isOnboardingCompleted ?? false
    }

    /// Profil yoksa oluştur, varsa güncelle. (Upsert)
    /// Her slide tamamlanınca çağrılır → veriler kaybolmaz.
    @discardableResult
    func saveOrUpdate(profile: OnboardingProfile) async -> Bool {
        guard let context = modelContext else { return false }

        // İlk kayıt mı yoksa güncelleme mi?
        if let existing = await fetchProfile() {
            // Güncelleme: context zaten tracking yapıyor → sadece save
            _ = existing  // Sessizce güncellenir (SwiftData @Model reference semantics)
            existing.firstName             = profile.firstName
            existing.ageYears              = profile.ageYears
            existing.weightKg              = profile.weightKg
            existing.heightCm              = profile.heightCm
            existing.biologicalSex         = profile.biologicalSex
            existing.activityLevel         = profile.activityLevel
            existing.nutritionGoal         = profile.nutritionGoal
            existing.allergiesJSON         = profile.allergiesJSON
            existing.dietPreferencesJSON   = profile.dietPreferencesJSON
            existing.isOnboardingCompleted = profile.isOnboardingCompleted
            existing.lastCompletedStep     = profile.lastCompletedStep
        } else {
            // Yeni kayıt
            context.insert(profile)
        }

        do {
            try context.save()
            return true
        } catch {
            print("❌ Profil kayıt hatası: \(error)")
            return false
        }
    }

    /// Sadece tamamlanan adımı güncelle — her slide'da çağrılır.
    /// Kullanıcı onboarding'i yarıda bırakırsa devam edebilir.
    func saveProgress(step: OnboardingStepType) async {
        guard let profile = await fetchProfile() else { return }
        profile.lastCompletedStep = max(profile.lastCompletedStep, step.rawValue)
        try? modelContext?.save()
    }

    /// Onboarding'i tamamlandı olarak işaretle.
    func completeOnboarding() async {
        guard let profile = await fetchProfile() else { return }
        profile.isOnboardingCompleted  = true
        profile.onboardingCompletedAt  = Date()
        try? modelContext?.save()
        print("🎉 Onboarding tamamlandı! Profil skoru: \(profile.profileCompletenessScore)/100")
    }

    /// Profili sil (hesap sıfırlama).
    func deleteProfile() async {
        guard let context = modelContext else { return }
        try? context.delete(model: OnboardingProfile.self)
        // Tüm DB dosyasını sil (daha temiz)
        try? FileManager.default.removeItem(at: profileDBURL)
        print("🗑️ Profil silindi")
    }
}

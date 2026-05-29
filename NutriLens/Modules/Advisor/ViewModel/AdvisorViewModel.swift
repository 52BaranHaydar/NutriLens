//
//  AdvisorViewModel.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  AÇIKLAMA:
//  NutritionAdvisorService ile UI arasındaki köprü.
//  FoodPersistenceService'den bugünün öğünlerini çeker,
//  NutritionAdvisorService'e iletir, sonucu @Published state'e yazar.
//

import Foundation
import Combine

// MARK: - AdvisorViewState
enum AdvisorViewState {
    case idle
    case loading
    case success(NutritionAdvice)
    case error(String)
}

// MARK: - AdvisorViewModel
@MainActor
final class AdvisorViewModel: ObservableObject {

    // MARK: - Published State
    @Published private(set) var state: AdvisorViewState = .idle
    @Published private(set) var todaysCalories: Double  = 0
    @Published private(set) var todaysFoods: [FoodItem] = []

    // MARK: - Bağımlılıklar
    private let advisorService:     NutritionAdvisorServiceProtocol
    private let persistenceService: FoodPersistenceService

    init(
        advisorService: NutritionAdvisorServiceProtocol? = nil,
        persistenceService: FoodPersistenceService? = nil
    ) {
        self.advisorService     = advisorService ?? NutritionAdvisorService()
        self.persistenceService = persistenceService ?? FoodPersistenceService()
    }

    // MARK: - Tavsiye İste

    /// Belirli bir gıda için tavsiye al.
    /// ViewModel tüm bağlamı (bugünün öğünleri, profil) toplar ve servise gönderir.
    func requestAdvice(for foodItem: FoodItem) {
        state = .loading

        Task {
            do {
                // Bugünün öğünlerini çek
                let todayRecords = await persistenceService.fetchToday()
                todaysFoods = todayRecords.map { $0.toFoodItem() }
                todaysCalories = await persistenceService.todayTotalCalories()

                // Kullanıcı profilini çek (Phase 3'te SwiftData'dan gelecek)
                let profile = UserNutritionProfile.defaultProfile()

                // Tavsiye servisi çağır — cache veya API
                let advice = try await advisorService.getAdvice(
                    for: foodItem,
                    todaysFoods: todaysFoods,
                    profile: profile
                )

                state = .success(advice)

            } catch let error as AdvisorError {
                state = .error(error.localizedDescription ?? "Bilinmeyen hata")
            } catch {
                state = .error("Tavsiye alınamadı. İnternet bağlantınızı kontrol edin.")
            }
        }
    }

    /// Önbelleği temizle ve yeniden dene
    func retry(for foodItem: FoodItem) {
        AdviceCache.shared.clearAll()
        requestAdvice(for: foodItem)
    }
}

//
//  CalorieBalanceService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  HealthKit'ten gelen "yakılan kalori" ile
//  FoodPersistenceService'den gelen "tüketilen kalori"yi
//  birleştirerek Net Kalori Dengesi hesaplar.
//
//  NET KALORİ DENGESİ FORMÜLÜ:
//  ┌──────────────────────────────────────────────────────────┐
//  │  Kalan = Hedef + Yakılan(Aktif) - Tüketilen             │
//  │                                                          │
//  │  Örn: Hedef 2000, Yakılan 400, Tüketilen 800            │
//  │  Kalan = 2000 + 400 - 800 = 1600 kcal                   │
//  │                                                          │
//  │  Bu "Egzersiz kalori iadesi" modeli:                     │
//  │  Antrenman yaptıysan daha fazla yiyebilirsin.            │
//  │  MyFitnessPal'ın kullandığı model budur.                 │
//  └──────────────────────────────────────────────────────────┘
//
//  CONCURRENCy MODELİ:
//  HealthKit query (background) + SwiftData fetch (main) aynı anda.
//  `async let` ile paralel çalıştırılır → toplam bekleme süresi
//  max(HK süresi, SwiftData süresi) = daha hızlı.
//

import Foundation
import Combine

// MARK: - NetCalorieBalance
/// Bir güne ait net kalori dengesi anlık görüntüsü (snapshot).
/// Bu struct UI'ın ihtiyaç duyduğu tüm analitik değerleri tutar.
struct NetCalorieBalance {

    let date: Date

    // Ham değerler
    let dailyCalorieTarget: Double     // Kullanıcı hedefi (profil)
    let consumedCalories: Double       // Bugün yenilen
    let activeEnergyBurned: Double     // Apple Watch / Health'ten
    let basalEnergyBurned: Double      // Bazal metabolizma (BMR)

    // Hesaplanan değerler
    var totalEnergyBurned: Double { activeEnergyBurned + basalEnergyBurned }

    /// HealthKit + Hedef ile kalan kalori
    /// Antrenman yaptıysan bu değer artar → teşvik edici
    var remainingCalories: Double {
        dailyCalorieTarget + activeEnergyBurned - consumedCalories
    }

    /// Sadece hedef - tüketilen (HealthKit olmadan)
    var remainingWithoutExercise: Double {
        dailyCalorieTarget - consumedCalories
    }

    /// Net kalori: Tüketilen - Toplam yakılan
    /// Pozitif: Kalori fazlası (kilo alma riski)
    /// Negatif: Kalori açığı (kilo verme)
    var netCalories: Double { consumedCalories - totalEnergyBurned }

    /// Günlük hedefin yüzde kaçı tamamlandı?
    var consumptionProgress: Double {
        guard dailyCalorieTarget > 0 else { return 0 }
        return min(1.0, consumedCalories / dailyCalorieTarget)
    }

    /// HealthKit verisi mevcut mu?
    var hasHealthKitData: Bool { activeEnergyBurned > 0 || basalEnergyBurned > 0 }

    /// Kullanıcıya gösterilecek ana mesaj
    var statusMessage: String {
        if remainingCalories > 500 {
            return "Harika gidiyorsun! \(Int(remainingCalories)) kcal daha yiyebilirsin."
        } else if remainingCalories > 0 {
            return "Dikkatli ol! Sadece \(Int(remainingCalories)) kcal kaldı."
        } else {
            return "Günlük hedefini \(Int(abs(remainingCalories))) kcal aştın."
        }
    }

    /// Durum renk kodu (UI progress bar için)
    var statusColor: String {  // Hex
        switch consumptionProgress {
        case ..<0.6:   return "#34C759"  // Yeşil — güvenli
        case ..<0.85:  return "#FF9500"  // Turuncu — dikkat
        default:       return "#FF3B30"  // Kırmızı — aşım
        }
    }

    /// Sıfır dengesi (HealthKit veya FoodService olmadan kullanım için)
    static func empty(target: Double) -> NetCalorieBalance {
        NetCalorieBalance(
            date: Date(),
            dailyCalorieTarget: target,
            consumedCalories: 0,
            activeEnergyBurned: 0,
            basalEnergyBurned: 0
        )
    }
}

// MARK: - MacroBalance
/// Protein, karbonhidrat, yağ dengesi
struct MacroBalance {
    let consumed: NutritionInfo
    let target: MacroTargets
    var proteinProgress:  Double { min(1.0, consumed.protein / target.protein) }
    var carbProgress:     Double { min(1.0, consumed.carbohydrates / target.carbs) }
    var fatProgress:      Double { min(1.0, consumed.fat / target.fat) }
}

struct MacroTargets {
    let protein: Double
    let carbs:   Double
    let fat:     Double
}

// MARK: - CalorieBalanceService
/// Veri kaynaklarını birleştiren analitik koordinatör.
/// `@MainActor` → @Published değişkenleri UI thread'de günceller.
@MainActor
final class CalorieBalanceService: ObservableObject {

    // MARK: - Published State (UI'a Bağlanan)
    @Published private(set) var todayBalance: NetCalorieBalance = .empty(target: 2000)
    @Published private(set) var weeklyData: [(Date, Double)] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var healthKitStatus: HealthKitAuthorizationStatus = .notDetermined

    // MARK: - Bağımlılıklar
    private let healthKit:   HealthKitManager
    private let persistence: FoodPersistenceService
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init
    init(
        healthKit:   HealthKitManager   = .shared,
        persistence: FoodPersistenceService? = nil
    ) {
        self.healthKit   = healthKit
        self.persistence = persistence ?? FoodPersistenceService()
    }

    // MARK: - ─── ANA SENKRONIZASYON ───

    /// Tüm veri kaynaklarını senkronize eder ve NetCalorieBalance hesaplar.
    ///
    /// PARALEL SORGU MİMARİSİ:
    /// HealthKit query ve SwiftData fetch aynı anda başlar.
    /// En yavaş hangisiyse o kadar beklenir (max süre, toplam değil).
    ///
    ///   HealthKit query ─── 200ms ──┐
    ///                                ├─ await her ikisi → 300ms
    ///   SwiftData fetch  ─── 300ms ─┘
    ///
    ///   Sıralı olsaydı: 200 + 300 = 500ms
    ///   Paralel:                    300ms → %40 daha hızlı
    func refreshBalance(profile: OnboardingProfile) async {
        isLoading = true
        defer { isLoading = false }

        // PARALEL SORGULAR (async let)
        async let consumedTask  = persistence.todayTotalCalories()
        async let activeTask    = fetchActiveEnergy()
        async let basalTask     = fetchBasalEnergy()
        async let weeklyTask    = fetchWeeklyData()
        async let macrosTask    = fetchTodayMacros()

        // Tümünü bekle — hepsi tamamlanınca devam et
        let (consumed, active, basal, weekly, _) = await (
            consumedTask,
            activeTask,
            basalTask,
            weeklyTask,
            macrosTask
        )

        // NetCalorieBalance oluştur
        todayBalance = NetCalorieBalance(
            date:               Date(),
            dailyCalorieTarget: profile.dailyCalorieTarget,
            consumedCalories:   consumed,
            activeEnergyBurned: active,
            basalEnergyBurned:  basal
        )

        weeklyData = weekly

        // HealthKit verisi varsa Apple Health'e de gönder
        if active > 0 {
            print("📊 Net denge hesaplandı: tüketilen=\(Int(consumed)), yakılan=\(Int(active+basal)), kalan=\(Int(todayBalance.remainingCalories))")
        }
    }

    // MARK: - ─── HEALTHKİT ENTEGRASYONU ───

    /// HealthKit izni iste ve arka plan gözlemcisini başlat.
    func setupHealthKit() async {
        let status = await healthKit.requestAuthorization()
        healthKitStatus = status

        switch status {
        case .available:
            print("✅ HealthKit izni verildi")
            await setupBackgroundObserver()

        case .denied:
            print("⚠️ HealthKit izni reddedildi — HealthKit olmadan devam")
            // Graceful Degradation: Uygulama HealthKit olmadan çalışır
            // Sadece manuel girilen veriler kullanılır

        case .notAvailable:
            print("ℹ️ Bu cihazda HealthKit yok (iPad veya Simulator)")

        case .notDetermined, .restricted:
            print("ℹ️ HealthKit durumu belirsiz")
        }
    }

    /// Apple Watch veya başka kaynaktan yeni veri gelince yenile.
    private func setupBackgroundObserver() async {
        await healthKit.enableBackgroundDelivery(for: .activeEnergyBurned) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Profil gereksiz, sadece enerji verisini güncelle
                let active = await self.fetchActiveEnergy()
                let basal  = await self.fetchBasalEnergy()

                self.todayBalance = NetCalorieBalance(
                    date:               Date(),
                    dailyCalorieTarget: self.todayBalance.dailyCalorieTarget,
                    consumedCalories:   self.todayBalance.consumedCalories,
                    activeEnergyBurned: active,
                    basalEnergyBurned:  basal
                )
                print("🔄 HealthKit güncelleme alındı — denge yenilendi")
            }
        }
    }

    // MARK: - ─── YEMEK → APPLE HEALTH YAZMA ───

    /// Tanınan yemeği Apple Health'e kaydeder.
    /// Kullanıcı Health uygulamasında "Beslenme" sekmesinde görür.
    func syncFoodToHealth(_ foodItem: FoodItem) async {
        guard healthKitStatus == .available else { return }

        do {
            try await healthKit.writeDietaryEnergy(
                foodItem.nutrition.calories,
                mealName: foodItem.displayName,
                date: foodItem.capturedAt
            )
        } catch {
            // Graceful: Yazma başarısız olursa sessizce devam
            print("⚠️ Health'e yazma başarısız (sessizce geçildi): \(error)")
        }
    }

    // MARK: - Fetch Yardımcıları (Graceful Degradation ile)

    private func fetchActiveEnergy() async -> Double {
        do {
            return try await healthKit.fetchTodayActiveEnergy()
        } catch {
            // HealthKit başarısız → 0 döndür, crash etme
            return 0
        }
    }

    private func fetchBasalEnergy() async -> Double {
        let profile = OnboardingProfile()  // Phase 4'te persistence'dan gelecek
        return profile.bmr / 24 * Double(Calendar.current.component(.hour, from: Date()))
        // Gerçek bazal HealthKit'ten gelmeden önce BMR'den tahmin ederiz
    }

    private func fetchWeeklyData() async -> [(Date, Double)] {
        do {
            return try await healthKit.fetchWeeklyActiveEnergy()
        } catch {
            return []
        }
    }

    private func fetchTodayMacros() async -> NutritionInfo? {
        let records = await persistence.fetchToday()
        guard !records.isEmpty else { return nil }

        let totalCalories = records.reduce(0) { $0 + $1.calories }
        let totalProtein  = records.reduce(0) { $0 + $1.protein }
        let totalCarbs    = records.reduce(0) { $0 + $1.carbohydrates }
        let totalFat      = records.reduce(0) { $0 + $1.fat }

        return NutritionInfo(
            calories: totalCalories,
            protein: totalProtein,
            carbohydrates: totalCarbs,
            fat: totalFat,
            fiber: nil,
            sugar: nil,
            source: .remoteDatabase
        )
    }
}

// MARK: - NutritionAdvisorService + HealthKit Entegrasyonu
/// Phase 3'teki advisor servisini HealthKit verisiyle zenginleştiren extension.
/// Open/Closed Principle: Mevcut kodu değiştirmeden genişletiyoruz.
extension NutritionAdvisorService {

    /// NetCalorieBalance'ı prompt context'ine enjekte eder.
    ///
    /// HealthKit verisiyle AI tavsiyesi:
    ///   "Bugün 400 kcal yaktın, 800 kcal yedin.
    ///    Hedefin 2000. Kalan 1600 kcal. Akşam yemeğin için:..."
    ///
    /// HealthKit verisi olmadan AI tavsiyesi:
    ///   "Bugün 800 kcal yedin. Hedefin 2000. Kalan 1200 kcal..."
    func getAdvice(
        for foodItem: FoodItem,
        todaysFoods: [FoodItem],
        profile: OnboardingProfile,
        balance: NetCalorieBalance
    ) async throws -> NutritionAdvice {

        let enrichedPrompt = buildHealthKitEnrichedPrompt(
            foodItem: foodItem,
            todaysFoods: todaysFoods,
            profile: profile,
            balance: balance
        )

        let contextBuilder = PersonaContextBuilder()
        let systemPrompt   = contextBuilder.buildSystemPrompt(from: profile)

        let cacheKey = AdviceCache.makeKey(
            foodLabel: foodItem.rawLabel,
            consumedCalories: balance.consumedCalories,
            profile: OnboardingProfileBridge.toNutritionProfile(profile)
        )

        if let cached = cache.get(key: cacheKey) { return cached }

        let rawResponse = try await apiClient.completeWithPersona(
            systemPrompt: systemPrompt,
            userPrompt: enrichedPrompt
        )

        let advice = try responseParser.parse(
            rawResponse: rawResponse,
            remainingCalories: balance.remainingCalories
        )

        cache.set(key: cacheKey, advice: advice)
        return advice
    }

    /// HealthKit verisini içeren zenginleştirilmiş prompt
    private func buildHealthKitEnrichedPrompt(
        foodItem: FoodItem,
        todaysFoods: [FoodItem],
        profile: OnboardingProfile,
        balance: NetCalorieBalance
    ) -> String {

        let healthKitSection: String = {
            if balance.hasHealthKitData {
                return """
                ## Apple Health Verileri (Doğrulanmış)
                - Aktif yakım: \(Int(balance.activeEnergyBurned)) kcal (Apple Watch)
                - Bazal metabolizma: \(Int(balance.basalEnergyBurned)) kcal
                - Toplam yakım: \(Int(balance.totalEnergyBurned)) kcal
                - Egzersiz sonrası kalan: \(Int(balance.remainingCalories)) kcal
                ⚠️ Kullanıcı bugün egzersiz yaptı — kalan kalorisi daha yüksek!
                """
            } else {
                return """
                ## Aktivite Verisi
                - HealthKit bağlı değil — sadece beslenme hedefi kullanılıyor
                - Kalan: \(Int(balance.remainingWithoutExercise)) kcal
                """
            }
        }()

        return """
        ## Günlük Özet
        - Hedef: \(Int(balance.dailyCalorieTarget)) kcal
        - Tüketilen: \(Int(balance.consumedCalories)) kcal
        - İlerleme: %\(Int(balance.consumptionProgress * 100))
        \(healthKitSection)

        ## Az Önce Yenen
        - \(foodItem.displayName): \(Int(foodItem.nutrition.calories)) kcal, \(String(format: "%.1f", foodItem.nutrition.protein))g protein

        ## Görev
        Bu verilere göre akşam yemeği ve kaçınılacak gıdaları öner.
        JSON formatında yanıt ver.
        """
    }
}

//
//  HealthKitManager.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  AÇIKLAMA:
//  Apple HealthKit ile tüm iletişimi yöneten merkezi sınıf.
//  HKHealthStore üzerinden izin yönetimi, veri okuma ve yazma,
//  arka plan güncellemeleri bu sınıfta koordine edilir.
//
//  MİMARİ KARAR: Neden `actor`?
//  HKHealthStore callback'leri keyfi thread'lerde gelir.
//  `actor` anahtar kelimesi, Swift Concurrency modelinde
//  otomatik mutual exclusion sağlar → race condition riski sıfır.
//  Geleneksel DispatchQueue + lock kombinasyonundan üstün.
//
//  GRACEFUL DEGRADATION STRATEJİSİ:
//  HealthKit kullanılamaz veya izin reddedilirse uygulama çökmez.
//  HealthKit verisi "bonus" olarak ele alınır — olmadan da çalışır.
//  Bu yaklaşım iPad (HealthKit yok) ve izin vermeyen kullanıcılar için kritik.
//
//  VERİ AKIŞI:
//  HKHealthStore → HKStatisticsQuery (async) → HealthSample
//  → CalorieBalanceService → NutritionAdvisorService → UI
//

import HealthKit
import Foundation
import Combine

// MARK: - HealthSample
/// HealthKit'ten gelen tek bir ölçüm değeri.
/// Tip-güvenli sarmalayıcı — ham HKSample yerine bu kullanılır.
struct HealthSample {
    let type: HealthDataType
    let value: Double
    let unit: HKUnit
    let startDate: Date
    let endDate: Date
    let source: String  // Hangi cihazdan (iPhone, Apple Watch, vb.)

    var isFromAppleWatch: Bool {
        source.lowercased().contains("watch")
    }
}

// MARK: - HealthDataType
/// Uygulamamızın erişeceği HealthKit veri tiplerini enum ile tanımlar.
/// Enum kullanmak: Hatalı tip string girilmesini compile-time'da önler.
enum HealthDataType: CaseIterable {
    case activeEnergyBurned     // Aktif kalori — en önemli
    case basalEnergyBurned      // Bazal metabolizma (dinlenme)
    case stepCount              // Adım sayısı — aktivite bağlamı
    case heartRate              // Kalp atışı — aktivite yoğunluğu
    case bodyMass               // Vücut ağırlığı — profil sync
    case height                 // Boy — profil sync
    case dietaryEnergyConsumed  // Besin enerjisi — uygulamamız YAZAR

    /// HKObjectType karşılığı — HealthKit API'sine bu tip gönderilir.
    var hkObjectType: HKObjectType? {
        switch self {
        case .activeEnergyBurned:
            return HKObjectType.quantityType(forIdentifier: .activeEnergyBurned)
        case .basalEnergyBurned:
            return HKObjectType.quantityType(forIdentifier: .basalEnergyBurned)
        case .stepCount:
            return HKObjectType.quantityType(forIdentifier: .stepCount)
        case .heartRate:
            return HKObjectType.quantityType(forIdentifier: .heartRate)
        case .bodyMass:
            return HKObjectType.quantityType(forIdentifier: .bodyMass)
        case .height:
            return HKObjectType.quantityType(forIdentifier: .height)
        case .dietaryEnergyConsumed:
            return HKObjectType.quantityType(forIdentifier: .dietaryEnergyConsumed)
        }
    }

    var hkQuantityType: HKQuantityType? {
        hkObjectType as? HKQuantityType
    }
}

// MARK: - HealthKitAuthorizationStatus
/// İzin durumunu uygulama katmanına taşıyan enum.
/// HKAuthorizationStatus'u doğrudan UI'a açmıyoruz — abstraction katmanı.
enum HealthKitAuthorizationStatus {
    case available          // HealthKit mevcut ve izin verildi
    case notAvailable       // HealthKit bu cihazda yok (bazı iPad'ler)
    case notDetermined      // Henüz sorulmadı
    case denied             // Kullanıcı reddetti
    case restricted         // Ebeveyn kontrolü / MDM ile kısıtlı
}

// MARK: - HealthKitError
enum HealthKitError: Error, LocalizedError {
    case notAvailableOnDevice
    case authorizationFailed(Error)
    case queryFailed(Error)
    case noDataFound
    case invalidDataType

    var errorDescription: String? {
        switch self {
        case .notAvailableOnDevice:        return "Bu cihazda HealthKit kullanılamıyor."
        case .authorizationFailed(let e):  return "İzin hatası: \(e.localizedDescription)"
        case .queryFailed(let e):          return "Veri sorgu hatası: \(e.localizedDescription)"
        case .noDataFound:                 return "Bu dönem için veri bulunamadı."
        case .invalidDataType:             return "Geçersiz veri tipi."
        }
    }
}

// MARK: - HealthKitManager (actor)
/// HealthKit operasyonları için thread-safe koordinatör.
///
/// `actor` kullanımının avantajı:
///   - Her property ve metod otomatik olarak serialized çalışır
///   - `nonisolated` ile gereken metodlar sync çağrılabilir
///   - Swift Concurrency ile tam uyumlu — `async/await` doğal
actor HealthKitManager {

    // MARK: - Singleton
    static let shared = HealthKitManager()

    // MARK: - HKHealthStore
    /// HKHealthStore: HealthKit'in kapı bekçisi.
    /// Apple, tek bir instance kullanılmasını önerir.
    /// `nonisolated` → actor dışından da erişilebilir (init için)
    nonisolated let store = HKHealthStore()

    // MARK: - İzin Setleri

    /// Uygulamamızın OKUYACAĞI veri tipleri
    private var readPermissions: Set<HKObjectType> {
        Set(HealthDataType.allCases.compactMap {
            // dietaryEnergyConsumed hariç — biz yazıyoruz, okumuyoruz (başkası yazdıysa okuruz)
            $0.hkObjectType
        })
    }

    /// Uygulamamızın YAZACAĞI veri tipleri
    private var writePermissions: Set<HKSampleType> {
        // Sadece besin enerjisini Apple Health'e yazıyoruz
        // Kullanıcının Health uygulamasında görmesi için
        let types: [HKQuantityTypeIdentifier] = [.dietaryEnergyConsumed]
        return Set(types.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
    }

    // MARK: - Observer Query Yönetimi
    /// Aktif observer query'leri — bellek sızıntısını önlemek için takip edilir
    private var activeObserverQueries: [HKObserverQuery] = []

    // MARK: - Durum Takibi
    private var authorizationStatus: HealthKitAuthorizationStatus = .notDetermined

    // MARK: - Init
    private init() {}

    // MARK: - ─── İZİN YÖNETİMİ ───

    /// Cihazda HealthKit var mı kontrol et, varsa izin iste.
    ///
    /// Neden `nonisolated` değil?
    /// HKHealthStore.requestAuthorization async → actor context'te çalışmalı.
    ///
    /// ÖNEMLI: HealthKit izin iletişim kutusu her soruda gösterilmez.
    /// Kullanıcı "Reddet" derse sonraki sorgular sessizce geçer.
    /// Bu Apple'ın tasarımı — gizlilik korunur.
    func requestAuthorization() async -> HealthKitAuthorizationStatus {

        // ADIM 1: HealthKit bu cihazda var mı?
        // iPad Wi-Fi only ve bazı eski cihazlarda HealthKit yoktur.
        guard HKHealthStore.isHealthDataAvailable() else {
            authorizationStatus = .notAvailable
            print("⚠️ HealthKit bu cihazda kullanılamıyor.")
            return .notAvailable
        }

        // ADIM 2: İzin iste
        // requestAuthorization ASLA hata fırlatmaz (Apple tasarımı).
        // Reddedilse bile başarılı döner — status'u ayrıca sorgulamalıyız.
        do {
            try await store.requestAuthorization(
                toShare: writePermissions,
                read:    readPermissions
            )

            // ADIM 3: Gerçek izin durumunu kontrol et
            let status = checkAuthorizationStatus(for: .activeEnergyBurned)
            authorizationStatus = status
            return status

        } catch {
            authorizationStatus = .denied
            print("❌ HealthKit izin hatası: \(error)")
            return .denied
        }
    }

    /// Belirli bir veri tipi için mevcut izin durumunu döndürür.
    func checkAuthorizationStatus(for type: HealthDataType) -> HealthKitAuthorizationStatus {
        guard HKHealthStore.isHealthDataAvailable() else { return .notAvailable }

        guard let hkType = type.hkObjectType else { return .notAvailable }

        switch store.authorizationStatus(for: hkType) {
        case .sharingAuthorized:   return .available
        case .sharingDenied:       return .denied
        case .notDetermined:       return .notDetermined
        @unknown default:          return .notDetermined
        }
    }

    // MARK: - ─── VERİ OKUMA ───

    /// Belirtilen dönem için toplam aktif kalori miktarını getirir.
    ///
    /// NEDEN HKStatisticsQuery?
    /// Tek tek her sample yerine aggregate (toplam) değeri verir.
    /// Bugün yakılan toplam kalori → tek sorgu → tek Double değer.
    ///
    /// ASYNC/AWAIT DÖNÜŞÜMÜ:
    /// HKStatisticsQuery callback-based. `withCheckedContinuation`
    /// bunu modern async/await API'sine dönüştürür.
    func fetchActiveEnergyBurned(
        from startDate: Date,
        to endDate: Date
    ) async throws -> Double {

        guard HKHealthStore.isHealthDataAvailable() else {
            throw HealthKitError.notAvailableOnDevice
        }

        guard let energyType = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) else {
            throw HealthKitError.invalidDataType
        }

        let predicate = HKQuery.predicateForSamples(
            withStart: startDate,
            end:       endDate,
            options:   .strictStartDate
        )

        // Callback → async/await köprüsü
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType:      energyType,
                quantitySamplePredicate: predicate,
                options:           .cumulativeSum  // Toplam al
            ) { _, statistics, error in

                if let error {
                    continuation.resume(throwing: HealthKitError.queryFailed(error))
                    return
                }

                // .cumulativeSum → .sumQuantity() ile sonuç alınır
                let kcal = statistics?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                continuation.resume(returning: kcal)
            }

            self.store.execute(query)
        }
    }

    /// Bugünün aktif kalori verisini getirir (kolaylık metodu).
    func fetchTodayActiveEnergy() async throws -> Double {
        let calendar   = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        let endOfDay   = calendar.date(byAdding: .day, value: 1, to: startOfDay)!
        return try await fetchActiveEnergyBurned(from: startOfDay, to: endOfDay)
    }

    /// Bazal metabolizma + aktif kalori → toplam günlük yakım
    func fetchTotalEnergyBurned(for date: Date = Date()) async throws -> Double {
        let calendar   = Calendar.current
        let startOfDay = calendar.startOfDay(for: date)
        let endOfDay   = calendar.date(byAdding: .day, value: 1, to: startOfDay)!

        // İki sorguyu paralel çalıştır (async let → eş zamanlı)
        async let active = fetchEnergy(.activeEnergyBurned, from: startOfDay, to: endOfDay)
        async let basal  = fetchEnergy(.basalEnergyBurned,  from: startOfDay, to: endOfDay)

        // Her ikisi tamamlanınca topla
        let (activeKcal, basalKcal) = try await (active, basal)
        return activeKcal + basalKcal
    }

    /// Son 7 günlük aktif kalori verisini dizi olarak getirir (trend analizi).
    func fetchWeeklyActiveEnergy() async throws -> [(Date, Double)] {
        let calendar   = Calendar.current
        let endDate    = Date()
        let startDate  = calendar.date(byAdding: .day, value: -7, to: endDate)!

        guard let energyType = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) else {
            throw HealthKitError.invalidDataType
        }

        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate)

        // HKStatisticsCollectionQuery: Günlük aralıklara bölünmüş istatistik
        let interval = DateComponents(day: 1)  // Günlük aralık

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType:              energyType,
                quantitySamplePredicate:   predicate,
                options:                   .cumulativeSum,
                anchorDate:                calendar.startOfDay(for: Date()),
                intervalComponents:        interval
            )

            query.initialResultsHandler = { _, collection, error in
                if let error {
                    continuation.resume(throwing: HealthKitError.queryFailed(error))
                    return
                }

                var results: [(Date, Double)] = []

                collection?.enumerateStatistics(from: startDate, to: endDate) { stats, _ in
                    let kcal = stats.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                    results.append((stats.startDate, kcal))
                }

                continuation.resume(returning: results)
            }

            self.store.execute(query)
        }
    }

    // MARK: - ─── VERİ YAZMA ───

    /// Tanınan bir öğünü Apple Health'e yazar.
    ///
    /// Kullanıcı Health uygulamasını açtığında bu yemek kayıtlarını görür.
    /// "Transparency" — ne kalorisi tükettim, nereden geldi.
    func writeDietaryEnergy(_ kcal: Double, mealName: String, date: Date) async throws {

        guard let energyType = HKObjectType.quantityType(forIdentifier: .dietaryEnergyConsumed) else {
            throw HealthKitError.invalidDataType
        }

        // İzin kontrol
        guard store.authorizationStatus(for: energyType) == .sharingAuthorized else {
            print("⚠️ Besin enerjisi yazma izni yok — sessizce geç")
            return  // Hata fırlatma — Graceful Degradation
        }

        let quantity = HKQuantity(unit: .kilocalorie(), doubleValue: kcal)

        // Metadata: Hangi yemekten geldiği kaydedilir
        let metadata: [String: Any] = [
            HKMetadataKeyFoodType:    mealName,
            "NutriLensSource":        "NutriLens v1.0",
        ]

        let sample = HKQuantitySample(
            type:       energyType,
            quantity:   quantity,
            start:      date,
            end:        date,
            metadata:   metadata
        )

        try await store.save(sample)
        print("✅ Apple Health'e yazıldı: \(mealName) — \(Int(kcal)) kcal")
    }

    // MARK: - ─── ARKA PLAN GÜNCELLEMELERİ ───

    /// HealthKit yeni veri gelince uygulamayı arka planda uyarır.
    ///
    /// Kullanıcı Apple Watch'undan antrenman yapınca:
    ///   1. HealthKit veri güncellenir
    ///   2. Bu observer tetiklenir
    ///   3. CalorieBalanceService yeniden hesaplar
    ///   4. Widget/UI güncellenir
    ///
    /// PATTERB: HKObserverQuery + BGProcessingTask kombinasyonu
    func enableBackgroundDelivery(
        for type: HealthDataType,
        onUpdate: @escaping () -> Void
    ) async {
        guard let hkType = type.hkQuantityType else { return }

        // Arka plan teslimat sıklığı: .immediate → veri gelince hemen
        // .hourly veya .daily → daha az pil tüketimi
        do {
            try await store.enableBackgroundDelivery(for: hkType, frequency: .immediate)
        } catch {
            print("⚠️ Arka plan teslimatı etkinleştirilemedi: \(error)")
            return
        }

        // Observer query: Yeni veri gelince callback
        let query = HKObserverQuery(sampleType: hkType, predicate: nil) { _, completionHandler, error in
            if let error {
                print("⚠️ Observer query hatası: \(error)")
            } else {
                onUpdate()
            }
            // KRITIK: completionHandler her durumda çağrılmalı
            // Aksi halde arka plan teslimat devre dışı kalır
            completionHandler()
        }

        activeObserverQueries.append(query)
        store.execute(query)
        print("✅ Arka plan HealthKit gözlemcisi aktif: \(type)")
    }

    /// Tüm observer query'leri durdur (çıkış/hesap silme)
    func disableAllBackgroundDelivery() {
        activeObserverQueries.forEach { store.stop($0) }
        activeObserverQueries.removeAll()
        store.disableAllBackgroundDelivery { _, _ in }
    }

    // MARK: - Yardımcı

    private func fetchEnergy(
        _ identifier: HKQuantityTypeIdentifier,
        from startDate: Date,
        to endDate: Date
    ) async throws -> Double {
        guard let type = HKObjectType.quantityType(forIdentifier: identifier) else { return 0 }

        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: type,
                                          quantitySamplePredicate: predicate,
                                          options: .cumulativeSum) { _, stats, error in
                if let error { continuation.resume(throwing: error); return }
                let val = stats?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                continuation.resume(returning: val)
            }
            self.store.execute(query)
        }
    }
}

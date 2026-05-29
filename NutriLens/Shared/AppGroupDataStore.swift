//
//  AppGroupDataStore.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  AÇIKLAMA:
//  WidgetKit, ana uygulamanın belleğine ASLA doğrudan erişemez.
//  İkisi ayrı process'lerde çalışır (sandbox izolasyonu).
//  AppGroup: Her iki tarafın okuyabileceği ortak bir depolama alanı.
//
//  MİMARİ:
//  ┌─────────────────┐   AppGroup   ┌──────────────────┐
//  │   NutriLens     │ ←──────────→ │  NutriLensWidget │
//  │   (Ana App)     │  Shared      │  (Extension)     │
//  │                 │  Container   │                  │
//  │  SwiftData DB   │──┐           │  TimelineProvider│
//  │  HealthKit      │  │           │  WidgetView      │
//  └─────────────────┘  │           └──────────────────┘
//                       │
//                       ▼
//              UserDefaults (suite)
//              + FileManager (shared)
//
//  İKİ KATMANLI DEPOLAMA:
//  L1: UserDefaults (suiteName) → Küçük veri, anlık widget snapshot
//  L2: Shared File Container    → Haftalık grafik verisi (büyük JSON)
//
//  APP GROUP KURULUM (Xcode):
//  Main Target → Signing & Capabilities → App Groups → +
//    → "group.com.nutrilens.shared"
//  Widget Extension → aynı App Group ekle
//

import Foundation
import SwiftUI
import WidgetKit

// MARK: - AppGroup Sabiti
/// Bu string her iki hedefte (target) de AYNI olmalı.
/// Farklı olursa veri paylaşımı sessizce başarısız olur.
enum AppGroup {
    static let identifier = "group.com.nutrilens.shared"

    /// Shared UserDefaults — Widget ve Ana Uygulama buradan okur/yazar
    static var defaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }

    /// Shared container URL — büyük JSON dosyaları için
    static var containerURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: identifier
        )
    }
}

// MARK: - WidgetSnapshot
/// Widget'ın göstereceği anlık veri paketi.
/// Codable → UserDefaults'a JSON olarak yazılır.
///
/// NEDEN MİNİMAL?
/// Widget process'i hafif olmalı — az bellek, az CPU.
/// Sadece göstermek için gereken veriyi taşıyoruz.
struct WidgetSnapshot: Codable {
    let date: Date
    let consumedCalories: Double
    let targetCalories: Double
    let activeEnergyBurned: Double
    let topFoodToday: String?   // "Pizza, Salata, Burger"
    let streakDays: Int         // Kaç gündür hedef tutturuldu

    // Computed (Codable değil — runtime hesabı)
    var progress: Double {
        guard targetCalories > 0 else { return 0 }
        return min(1.0, consumedCalories / targetCalories)
    }

    var remainingCalories: Double {
        max(0, targetCalories + activeEnergyBurned - consumedCalories)
    }

    var statusEmoji: String {
        switch progress {
        case ..<0.5:  return "🟢"
        case ..<0.85: return "🟡"
        default:      return "🔴"
        }
    }

    /// Hiç veri yokken placeholder
    static var placeholder: WidgetSnapshot {
        WidgetSnapshot(
            date: Date(),
            consumedCalories: 1240,
            targetCalories: 2000,
            activeEnergyBurned: 320,
            topFoodToday: "Pizza, Salata",
            streakDays: 5
        )
    }

    /// Uygulama hiç açılmamış — "sync" durumu
    static var noData: WidgetSnapshot {
        WidgetSnapshot(
            date: Date(),
            consumedCalories: 0,
            targetCalories: 0,
            activeEnergyBurned: 0,
            topFoodToday: nil,
            streakDays: 0
        )
    }
}

// MARK: - WeeklyChartData
/// 7 günlük kalori verisi — haftalık grafik için
struct WeeklyChartData: Codable {
    struct DayData: Codable, Identifiable {
        let id: UUID
        let date: Date
        let consumed: Double
        let burned: Double
        let target: Double

        var net: Double { consumed - burned }
        var isGoalMet: Bool { consumed <= target }

        var dayLabel: String {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEE"
            formatter.locale = Locale(identifier: "tr_TR")
            return formatter.string(from: date)
        }
    }

    let days: [DayData]
    let generatedAt: Date

    var averageConsumed: Double {
        guard !days.isEmpty else { return 0 }
        return days.reduce(0) { $0 + $1.consumed } / Double(days.count)
    }

    var goalMetDays: Int { days.filter { $0.isGoalMet }.count }
}

// MARK: - AppGroupDataStore
/// Ana Uygulama ↔ Widget arasındaki veri köprüsünü yöneten servis.
/// Ana Uygulama YAZAR, Widget OKUR.
final class AppGroupDataStore {

    // MARK: - Singleton
    static let shared = AppGroupDataStore()
    private init() {}

    // MARK: - UserDefaults Keys
    private enum Keys {
        static let widgetSnapshot   = "nutrilens.widget.snapshot"
        static let lastUpdateTime   = "nutrilens.widget.lastUpdate"
        static let streakDays       = "nutrilens.user.streak"
    }

    // MARK: - Shared File Names
    private enum FileNames {
        static let weeklyChart = "weekly_chart_data.json"
    }

    // MARK: - ─── ANA UYGULAMA TARAFINDA (YAZMA) ───

    /// Ana uygulama, widget için güncel snapshot yazar.
    /// Her yemek tarandıktan veya HealthKit güncellemesi gelince çağrılır.
    func writeWidgetSnapshot(_ snapshot: WidgetSnapshot) {
        do {
            let data = try JSONEncoder().encode(snapshot)
            AppGroup.defaults.set(data, forKey: Keys.widgetSnapshot)
            AppGroup.defaults.set(Date(), forKey: Keys.lastUpdateTime)

            // Widget'ı yenile — WidgetCenter'a bildir
            // Bu çağrı, widget'ın timeline'ını geçersiz kılar → yeniden sorgulanır
            WidgetCenter.shared.reloadTimelines(ofKind: "NutriLensCalorieWidget")

            #if DEBUG
            print("📊 Widget snapshot yazıldı: \(Int(snapshot.consumedCalories)) kcal")
            #endif

        } catch {
            print("❌ Widget snapshot yazılamadı: \(error)")
        }
    }

    /// Haftalık grafik verisini shared container'a yazar.
    /// Büyük veri → UserDefaults yerine dosya sistemi kullanılır.
    func writeWeeklyChartData(_ data: WeeklyChartData) {
        guard let containerURL = AppGroup.containerURL else { return }

        let fileURL = containerURL.appendingPathComponent(FileNames.weeklyChart)

        do {
            let jsonData = try JSONEncoder().encode(data)
            try jsonData.write(to: fileURL, options: .atomic)
        } catch {
            print("❌ Haftalık veri yazılamadı: \(error)")
        }
    }

    // MARK: - ─── WİDGET TARAFINDA (OKUMA) ───

    /// Widget, anlık snapshot'ı okur.
    /// Widget process'i her timeline refresh'te bu metodu çağırır.
    func readWidgetSnapshot() -> WidgetSnapshot? {
        guard let data = AppGroup.defaults.data(forKey: Keys.widgetSnapshot) else {
            return nil  // nil → Widget fallback gösterir
        }

        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Son güncelleme zamanını döndürür.
    /// Widget, verinin ne kadar eski olduğunu kullanıcıya göstermek için kullanır.
    func lastUpdateTime() -> Date? {
        AppGroup.defaults.object(forKey: Keys.lastUpdateTime) as? Date
    }

    /// Haftalık grafik verisini okur.
    func readWeeklyChartData() -> WeeklyChartData? {
        guard let containerURL = AppGroup.containerURL else { return nil }

        let fileURL = containerURL.appendingPathComponent(FileNames.weeklyChart)

        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(WeeklyChartData.self, from: data)
    }

    // MARK: - Streak Hesabı

    /// Kaç gündür kalori hedefi tutturuluyor?
    func updateStreak(goalMet: Bool) {
        let current = AppGroup.defaults.integer(forKey: Keys.streakDays)
        let newStreak = goalMet ? current + 1 : 0
        AppGroup.defaults.set(newStreak, forKey: Keys.streakDays)
    }

    func currentStreak() -> Int {
        AppGroup.defaults.integer(forKey: Keys.streakDays)
    }
}

// MARK: - FoodPersistenceService → AppGroup Köprüsü
/// Her yemek kaydedilince widget'ı günceller.
/// Bu extension, FoodPersistenceService'i modifiye etmeden genişletir.
extension FoodPersistenceService {

    /// Yemek kaydedip widget'ı güncelle.
    func saveAndSyncWidget(_ item: FoodItem, profile: OnboardingProfile) async {
        // 1. SwiftData'ya kaydet (mevcut metod)
        await save(item)

        // 2. Bugünün toplamını hesapla
        let consumed = await todayTotalCalories()
        let todayItems = await fetchToday()
        let topFoods = todayItems.prefix(3).map { $0.displayName }.joined(separator: ", ")

        // 3. Widget snapshot oluştur ve yaz
        let snapshot = WidgetSnapshot(
            date: Date(),
            consumedCalories: consumed,
            targetCalories: profile.dailyCalorieTarget,
            activeEnergyBurned: 0,  // HealthKit Phase 5'ten gelir
            topFoodToday: topFoods.isEmpty ? nil : topFoods,
            streakDays: AppGroupDataStore.shared.currentStreak()
        )

        AppGroupDataStore.shared.writeWidgetSnapshot(snapshot)
    }
}

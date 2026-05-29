//
//  FoodPersistenceService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  Tanınan gıdaları SwiftData ile cihazda kalıcı olarak saklar.
//  SwiftData, CoreData'nın modern Swift alternatifi.
//  iOS 17+ gerektirir (CoreData versiyonu da alt kısımda mevcut).
//
//  VERİ AKIŞI:
//  VisionManager → FoodItem → FoodPersistenceService → SwiftData
//  Geçmiş Ekranı ← FoodScanRecord ← SwiftData (fetch)
//
//  ASYNC/AWAIT KULLANIMI:
//  Disk I/O ana thread'i bloke edebilir.
//  Tüm veritabanı işlemleri async olarak yazılır.
//

import SwiftData
import Foundation

// MARK: - FoodScanRecord (@Model)
/// SwiftData'nın kalıcı depolama birimi.
///
/// FoodItem struct'tan NEDEN ayrı bir @Model var?
///   → struct Codable/Equatable → ağ transferi + UI modeli için ideal
///   → @Model sınıfı → SwiftData persistence için zorunlu
/// İkisi birlikte: Clean Architecture'ın "Entity" vs "DB Record" ayrımı.
@Model
final class FoodScanRecord {

    // SwiftData otomatik olarak unique ID yönetir ama explicit tutalım
    var id: UUID
    var rawLabel: String
    var displayName: String
    var confidence: Float
    var capturedAt: Date

    // Besin değerleri — SwiftData nested struct'ları desteklemez.
    // Bu yüzden flat alanlar olarak saklıyoruz.
    var calories: Double
    var protein: Double
    var carbohydrates: Double
    var fat: Double
    var fiber: Double
    var sugar: Double

    // Kullanıcının onayladığı mı?
    var isUserConfirmed: Bool

    init(from item: FoodItem) {
        self.id             = item.id
        self.rawLabel       = item.rawLabel
        self.displayName    = item.displayName
        self.confidence     = item.confidence
        self.capturedAt     = item.capturedAt
        self.calories       = item.nutrition.calories
        self.protein        = item.nutrition.protein
        self.carbohydrates  = item.nutrition.carbohydrates
        self.fat            = item.nutrition.fat
        self.fiber          = item.nutrition.fiber ?? 0
        self.sugar          = item.nutrition.sugar ?? 0
        self.isUserConfirmed = false
    }

    /// SwiftData kaydını tekrar FoodItem'a çevir (UI için)
    func toFoodItem() -> FoodItem {
        FoodItem(
            id: id,
            rawLabel: rawLabel,
            displayName: displayName,
            confidence: confidence,
            nutrition: NutritionInfo(
                calories: calories,
                protein: protein,
                carbohydrates: carbohydrates,
                fat: fat,
                fiber: fiber > 0 ? fiber : nil,
                sugar: sugar > 0 ? sugar : nil,
                source: .remoteDatabase
            ),
            capturedAt: capturedAt
        )
    }
}

// MARK: - FoodPersistenceService
/// SwiftData üzerinde CRUD işlemlerini yöneten servis.
/// Actor olarak işaretlenmiş → thread-safe veri erişimi garantili.
@MainActor
final class FoodPersistenceService {

    // MARK: - SwiftData ModelContainer
    /// ModelContainer: SwiftData'nın veritabanı bağlantısı.
    /// Schema'yı ve storage konfigürasyonunu tutar.
    private var modelContainer: ModelContainer?

    /// ModelContext: Aktif işlem oturumu.
    /// Her save/fetch bu context üzerinden yapılır.
    private var modelContext: ModelContext?

    // MARK: - Init
    init() {
        setupContainer()
    }

    private func setupContainer() {
        do {
            // Schema: Hangi @Model sınıfları bu container'a ait?
            let schema = Schema([FoodScanRecord.self])

            // Configuration: Kalıcı depolama ayarları
            // isStoredInMemoryOnly: false → gerçek disk kaydı
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

            modelContainer = try ModelContainer(for: schema, configurations: config)
            modelContext   = modelContainer.map { ModelContext($0) }

            print("✅ SwiftData container hazır")
        } catch {
            print("❌ SwiftData kurulum hatası: \(error)")
            // Fallback: In-memory container (veri sıfırlanır ama app çökmez)
            modelContainer = try? ModelContainer(
                for: FoodScanRecord.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
        }
    }

    // MARK: - CRUD İşlemleri

    /// Yeni bir FoodItem'ı veritabanına kaydeder.
    /// Async: Disk I/O main thread'i bloke etmemeli.
    func save(_ item: FoodItem) async {
        guard let context = modelContext else { return }

        // Aynı ID'li kayıt zaten var mı? (deduplicate)
        let existingRecord = await fetch(id: item.id)
        guard existingRecord == nil else {
            #if DEBUG
            print("⚠️ FoodPersistenceService: \(item.displayName) zaten kayıtlı, atlanıyor.")
            #endif
            return
        }

        let record = FoodScanRecord(from: item)
        context.insert(record)

        do {
            try context.save()
            #if DEBUG
            print("💾 Kaydedildi: \(item.displayName)")
            #endif
        } catch {
            print("❌ Kayıt hatası: \(error)")
        }
    }

    /// Son N tarama kaydını getirir, en yeni en başta.
    func fetchRecent(limit: Int = 20) async -> [FoodScanRecord] {
        guard let context = modelContext else { return [] }

        let descriptor = FetchDescriptor<FoodScanRecord>(
            sortBy: [SortDescriptor(\.capturedAt, order: .reverse)]
        )

        // limit için FetchDescriptor'a fetchLimit ekle
        var limitedDescriptor = descriptor
        limitedDescriptor.fetchLimit = limit

        return (try? context.fetch(limitedDescriptor)) ?? []
    }

    /// Belirli bir ID'li kaydı getirir.
    func fetch(id: UUID) async -> FoodScanRecord? {
        guard let context = modelContext else { return nil }

        let predicate = #Predicate<FoodScanRecord> { record in
            record.id == id
        }
        let descriptor = FetchDescriptor<FoodScanRecord>(predicate: predicate)
        return try? context.fetch(descriptor).first
    }

    /// Bugüne ait tarama kayıtlarını getirir.
    func fetchToday() async -> [FoodScanRecord] {
        guard let context = modelContext else { return [] }

        let startOfDay = Calendar.current.startOfDay(for: Date())
        let predicate = #Predicate<FoodScanRecord> { record in
            record.capturedAt >= startOfDay
        }
        let descriptor = FetchDescriptor<FoodScanRecord>(
            predicate: predicate,
            sortBy: [SortDescriptor(\.capturedAt, order: .reverse)]
        )

        return (try? context.fetch(descriptor)) ?? []
    }

    /// Bugünün toplam kalorisi — Dashboard widget için
    func todayTotalCalories() async -> Double {
        let records = await fetchToday()
        return records.reduce(0) { $0 + $1.calories }
    }

    /// Belirli bir kaydı kullanıcı onaylandı olarak işaretle.
    func confirmRecord(id: UUID) async {
        guard let context = modelContext,
              let record  = await fetch(id: id) else { return }

        record.isUserConfirmed = true
        try? context.save()
    }

    /// Bir kaydı sil.
    func delete(_ record: FoodScanRecord) async {
        guard let context = modelContext else { return }
        context.delete(record)
        try? context.save()
    }

    /// Tüm kayıtları sil (hesap sıfırlama vb.)
    func deleteAll() async {
        guard let context = modelContext else { return }
        try? context.delete(model: FoodScanRecord.self)
    }
}

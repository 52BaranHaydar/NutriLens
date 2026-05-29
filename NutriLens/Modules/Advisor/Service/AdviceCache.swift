//
//  AdviceCache.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  AÇIKLAMA:
//  OpenAI API çağrıları pahalıdır (~$0.002/request).
//  Aynı gıda için aynı kullanıcı profiliyle aynı tavsiye
//  defalarca çekilmemeli — önbellekten servisi edilmeli.
//
//  İKİ KATMANLI CACHE MİMARİSİ:
//  ┌─────────────────────────────────────────────────────────┐
//  │  L1: NSCache (Bellek içi)  → Hızlı, session boyunca   │
//  │  L2: Disk (JSON dosyası)   → Kalıcı, uygulama arası   │
//  └─────────────────────────────────────────────────────────┘
//
//  CACHE KEY STRATEJİSİ:
//  Key = SHA256(foodLabel + kalori_aralığı + diyet_kısıtları)
//  Kullanıcı ağırlığı key'e dahil edilmez (çok granüler → cache hit düşer)
//  Kalori ±50 aralıklarla gruplandırılır (50, 100, 150 ... → daha fazla hit)
//

import Foundation
import CryptoKit

// MARK: - AdviceEntry
/// Önbellekte saklanan tek bir tavsiye kaydı.
struct AdviceEntry: Codable {
    let key: String
    let advice: NutritionAdvice
    let cachedAt: Date

    /// Cache geçerlilik süresi: 24 saat.
    /// Gıda verisi değişmez ama API güncellenmesi olabilir.
    var isExpired: Bool {
        Date().timeIntervalSince(cachedAt) > 86_400  // 24 saat
    }
}

// MARK: - AdviceCache
final class AdviceCache {

    // MARK: - Singleton
    static let shared = AdviceCache()
    private init() { loadDiskCache() }

    // MARK: - L1: Bellek Cache (NSCache)
    /// NSCache: Sistem bellek baskısında otomatik temizler.
    /// Thread-safe: NSCache internally synchronized.
    private let memoryCache = NSCache<NSString, AdviceCacheWrapper>()

    // MARK: - L2: Disk Cache
    private var diskCache: [String: AdviceEntry] = [:]
    private let diskCacheURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("advice_cache.json")
    }()

    // MARK: - Cache Konfigürasyonu
    private let maxMemoryEntries = 50   // Max 50 tavsiye bellekte tutulur
    private let maxDiskEntries   = 200  // Disk'te max 200 kayıt

    // MARK: - Public API

    /// Cache'de tavsiye var mı? Varsa döndür.
    func get(key: String) -> NutritionAdvice? {

        // L1: Bellek cache'ine bak (en hızlı)
        if let wrapper = memoryCache.object(forKey: key as NSString) {
            if !wrapper.entry.isExpired {
                #if DEBUG
                print("💾 Cache HIT (bellek): \(key.prefix(8))...")
                #endif
                return wrapper.entry.advice
            } else {
                // Süresi dolmuş → temizle
                memoryCache.removeObject(forKey: key as NSString)
            }
        }

        // L2: Disk cache'ine bak
        if let entry = diskCache[key], !entry.isExpired {
            // L1'e de yaz (bir sonraki istek için hazır)
            memoryCache.setObject(AdviceCacheWrapper(entry: entry), forKey: key as NSString)
            #if DEBUG
            print("💿 Cache HIT (disk): \(key.prefix(8))...")
            #endif
            return entry.advice
        }

        #if DEBUG
        print("🔍 Cache MISS: \(key.prefix(8))...")
        #endif
        return nil
    }

    /// Tavsiyeyi önbelleğe yaz.
    func set(key: String, advice: NutritionAdvice) {
        let entry = AdviceEntry(key: key, advice: advice, cachedAt: Date())

        // L1: Belleğe yaz
        memoryCache.setObject(AdviceCacheWrapper(entry: entry), forKey: key as NSString)

        // L2: Diske yaz
        diskCache[key] = entry
        saveDiskCache()

        // Disk limiti aşıldıysa en eskiyi sil
        if diskCache.count > maxDiskEntries {
            pruneOldestDiskEntries()
        }
    }

    /// Belirtilen key'i önbellekten sil (kullanıcı profili değişti vb.)
    func invalidate(key: String) {
        memoryCache.removeObject(forKey: key as NSString)
        diskCache.removeValue(forKey: key)
        saveDiskCache()
    }

    /// Tüm önbelleği temizle (hesap sıfırlama, profil büyük değişim)
    func clearAll() {
        memoryCache.removeAllObjects()
        diskCache.removeAll()
        try? FileManager.default.removeItem(at: diskCacheURL)
    }

    // MARK: - Cache Key Üretici

    /// Deterministik, unique cache key üretir.
    ///
    /// KEY FORMÜLÜ:
    ///   SHA256(gıda_etiketi + kalori_bracket + protein_bracket + kısıtlamalar)
    ///
    /// Kalori "bracket": 150kcal → "150" (50'ye yuvarla)
    /// Bu sayede 147kcal ve 152kcal aynı cache entry'yi paylaşır → daha fazla hit.
    static func makeKey(
        foodLabel: String,
        consumedCalories: Double,
        profile: UserNutritionProfile
    ) -> String {
        let calorieBracket = Int((consumedCalories / 50).rounded()) * 50
        let restrictions   = profile.restrictions.map { $0.name }.sorted().joined(separator: ",")
        let goalString     = profile.nutritionGoal.rawValue

        let rawKey = "\(foodLabel)|\(calorieBracket)|\(goalString)|\(restrictions)"

        // SHA256 hash → URL-safe, sabit uzunluk (64 karakter)
        let data   = Data(rawKey.utf8)
        let hash   = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Disk Persistence

    private func saveDiskCache() {
        do {
            let data = try JSONEncoder().encode(diskCache)
            try data.write(to: diskCacheURL, options: .atomic)
        } catch {
            print("⚠️ Cache disk yazma hatası: \(error)")
        }
    }

    private func loadDiskCache() {
        guard let data = try? Data(contentsOf: diskCacheURL) else { return }
        diskCache = (try? JSONDecoder().decode([String: AdviceEntry].self, from: data)) ?? [:]

        // Süresi dolmuş kayıtları temizle
        let now = Date()
        diskCache = diskCache.filter { !$0.value.isExpired }
        saveDiskCache()
    }

    private func pruneOldestDiskEntries() {
        let sorted = diskCache.sorted { $0.value.cachedAt < $1.value.cachedAt }
        let toRemove = sorted.prefix(diskCache.count - maxDiskEntries)
        toRemove.forEach { diskCache.removeValue(forKey: $0.key) }
        saveDiskCache()
    }

    // MARK: - İstatistikler

    var memoryEntryCount: Int { memoryCache.totalCostLimit }  // Yaklaşık
    var diskEntryCount:   Int { diskCache.count }
}

// MARK: - NSCache Wrapper (NSCache AnyObject gerektirir)
/// NSCache sadece reference type (class) saklayabilir.
/// Struct olan AdviceEntry'yi bir class'a sarmalıyoruz.
final class AdviceCacheWrapper: NSObject {
    let entry: AdviceEntry
    init(entry: AdviceEntry) { self.entry = entry }
}

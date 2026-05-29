//
//  KeychainService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  Info.plist'te saklanan API anahtarları GÜVENSİZDİR:
//  - Binary içinde plaintext okunabilir (strings komutu ile)
//  - App Store review ekibi bu anahtarı görebilir
//  - Git'e commit edilirse kalıcı olarak sızar
//
//  KEYCHAIN NEDİR?
//  iOS'un donanım destekli şifreli anahtar-değer deposu.
//  Secure Enclave ile korunur. İlgili cihazda bile decrypt edilemez.
//  Uygulama silinse bile kalır (opsiyonel) → yeniden yüklemede sormaz.
//
//  ARCHITECTURE DECISION:
//  SecItem API'si C tabanlı ve verbose. Bu servis onu Swift'e sarmalar.
//  Generic tasarım: String, Data, Codable her şeyi depolayabilir.
//

import Foundation
import Security

// MARK: - KeychainError
enum KeychainError: Error, LocalizedError {
    case itemNotFound
    case duplicateItem
    case invalidData
    case unexpectedStatus(OSStatus)
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .itemNotFound:             return "Anahtar bulunamadı. Lütfen ayarlardan tekrar girin."
        case .duplicateItem:            return "Bu anahtar zaten kayıtlı."
        case .invalidData:              return "Anahtar verisi bozuk."
        case .encodingFailed:           return "Veri kodlanamadı."
        case .unexpectedStatus(let s):  return "Keychain hatası: \(s)"
        }
    }
}

// MARK: - KeychainKey
/// Tüm Keychain anahtarlarını merkezi olarak tanımlar.
/// Magic string kullanımını önler.
enum KeychainKey: String {
    case openAIApiKey        = "com.nutrilens.openai.apikey"
    case userAuthToken       = "com.nutrilens.user.authtoken"
    case encryptionKey       = "com.nutrilens.encryption.key"
}

// MARK: - KeychainService
/// iOS Security framework'ü üzerinde type-safe Keychain erişim katmanı.
///
/// KULLANIM:
///   // Yaz
///   try KeychainService.shared.save(apiKey, for: .openAIApiKey)
///   // Oku
///   let key = try KeychainService.shared.load(for: .openAIApiKey)
///   // Sil
///   try KeychainService.shared.delete(.openAIApiKey)
final class KeychainService {

    // MARK: - Singleton
    static let shared = KeychainService()
    private init() {}

    // MARK: - Servis Tanımlayıcısı
    /// Bu değer Keychain'de kaydın hangi uygulamaya ait olduğunu belirtir.
    /// Bundle identifier kullanmak en güvenli yaklaşım.
    private let service: String = Bundle.main.bundleIdentifier ?? "com.nutrilens.app"

    // MARK: - ─── YAZI OPERASYONLARİ ───

    /// String değer kaydeder (API key'ler için).
    func save(_ value: String, for key: KeychainKey) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }
        try save(data, for: key)
    }

    /// Data değer kaydeder.
    func save(_ data: Data, for key: KeychainKey) throws {
        // Önce mevcut kaydı sil (update için)
        try? delete(key)  // Hata yoksay — kayıt yoksa sorun değil

        // Keychain sorgu sözlüğü
        // kSecAttrAccessible: Cihaz kilidinin ne zaman açılacağını belirler.
        // .afterFirstUnlock → Arka planda (widget, background fetch) erişilebilir.
        // .whenUnlocked → Sadece uygulama açıkken erişilebilir (daha güvenli ama kısıtlayıcı).
        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      service,
            kSecAttrAccount:      key.rawValue,
            kSecValueData:        data,
            kSecAttrAccessible:   kSecAttrAccessibleAfterFirstUnlock,
            // Biyometrik koruma: FaceID/TouchID gerektir (opsiyonel, Phase 8)
            // kSecAttrAccessControl: SecAccessControlCreateWithFlags(...)
        ]

        let status = SecItemAdd(query as CFDictionary, nil)

        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    // MARK: - ─── OKUMA OPERASYONLARİ ───

    /// String değer okur.
    func load(for key: KeychainKey) throws -> String {
        let data = try loadData(for: key)
        guard let string = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return string
    }

    /// Data değer okur.
    func loadData(for key: KeychainKey) throws -> Data {
        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      service,
            kSecAttrAccount:      key.rawValue,
            kSecReturnData:       true,         // Data'yı döndür
            kSecMatchLimit:       kSecMatchLimitOne  // Tek sonuç
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw KeychainError.invalidData }
            return data
        case errSecItemNotFound:
            throw KeychainError.itemNotFound
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    // MARK: - ─── SİLME OPERASYONLARİ ───

    func delete(_ key: KeychainKey) throws {
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key.rawValue,
        ]

        let status = SecItemDelete(query as CFDictionary)

        // errSecItemNotFound: Zaten yoksa sorun değil
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Tüm uygulama Keychain verilerini sil (hesap silme).
    func deleteAll() throws {
        for key in KeychainKey.allCases {
            try delete(key)
        }
    }
}

// MARK: - KeychainKey: CaseIterable
extension KeychainKey: CaseIterable {}

// MARK: - OpenAI API Key Yönetici Extension
/// OpenAI API key'i özellikle yöneten kolaylık katmanı.
extension KeychainService {

    /// API key var mı?
    var hasOpenAIKey: Bool {
        (try? load(for: .openAIApiKey)) != nil
    }

    /// API key'i güvenli şekilde al.
    /// Yoksa detaylı hata döndürür.
    func getOpenAIKey() throws -> String {
        do {
            let key = try load(for: .openAIApiKey)
            guard !key.isEmpty, key.hasPrefix("sk-") else {
                throw KeychainError.invalidData
            }
            return key
        } catch KeychainError.itemNotFound {
            // İlk kurulumda Info.plist'e fallback (geçiş dönemi)
            if let plistKey = Bundle.main.object(forInfoDictionaryKey: "OPENAI_API_KEY") as? String,
               !plistKey.isEmpty, plistKey != "$(OPENAI_API_KEY)" {
                // Plist'ten buldu → Keychain'e taşı (migration)
                try? save(plistKey, for: .openAIApiKey)
                print("🔑 API key Info.plist'ten Keychain'e taşındı")
                return plistKey
            }
            throw KeychainError.itemNotFound
        }
    }

    /// API key'i Keychain'e kaydet (Settings ekranından).
    func saveOpenAIKey(_ key: String) throws {
        guard key.hasPrefix("sk-"), key.count > 20 else {
            throw KeychainError.invalidData
        }
        try save(key, for: .openAIApiKey)
        print("🔑 API key Keychain'e güvenli kaydedildi")
    }
}

// MARK: - OpenAIAPIClient Keychain Entegrasyonu
/// Phase 3'teki API client'ı Keychain kullanacak şekilde günceller.
extension OpenAIAPIClient {

    /// Keychain'den güvenli API key al.
    /// Info.plist'teki güvensiz yaklaşımın yerini alır.
    var secureApiKey: String {
        get throws {
            try KeychainService.shared.getOpenAIKey()
        }
    }
}

//
//  ErrorHandlingService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//

//  AÇIKLAMA:
//  Teknik hata kodlarını (OSStatus -34018, HTTP 429, URLError -1009)
//  kullanıcının anlayabileceği, harekete geçirebilecek mesajlara dönüştürür.
//
//  HATA YÖNETİM FELSEFESİ:
//  ❌ Kötü: "Error Domain=NSURLErrorDomain Code=-1009"  → Kullanıcı ne yapacak?
//  ✅ İyi:  "İnternet bağlantısı yok. Wi-Fi veya verini kontrol et." + Retry butonu
//
//  KATMANLAR:
//  1. NutriLensError   → Uygulamaya özel hata enum
//  2. ErrorMapper      → Teknik hata → NutriLensError dönüşümü
//  3. ErrorPresenter   → NutriLensError → UIAlertController gösterimi
//  4. RetryPolicy      → Otomatik yeniden deneme stratejisi
//

import Foundation
import UIKit

// MARK: - NutriLensError
/// Uygulamanın tüm hata durumlarını kapsayan merkezi enum.
/// Her case: kullanıcıya gösterilecek mesajı ve yapılacak eylemi içerir.
enum NutriLensError: Error {

    // Ağ hataları
    case noInternetConnection
    case requestTimeout
    case serverError(code: Int)
    case rateLimitExceeded

    // AI/API hataları
    case apiKeyMissing
    case apiKeyInvalid
    case aiServiceUnavailable
    case aiParseError

    // Kamera hataları
    case cameraPermissionDenied
    case cameraUnavailable
    case captureSessionFailed

    // HealthKit hataları
    case healthKitUnavailable
    case healthKitPermissionDenied

    // Veri hataları
    case persistenceError
    case profileIncomplete(missingFields: [String])

    // Genel
    case unknown(underlying: Error)

    // MARK: - Kullanıcı Mesajları

    /// Kullanıcıya gösterilecek kısa başlık
    var userFacingTitle: String {
        switch self {
        case .noInternetConnection:       return "Bağlantı Yok"
        case .requestTimeout:             return "Bağlantı Zaman Aşımı"
        case .serverError:                return "Sunucu Hatası"
        case .rateLimitExceeded:          return "Çok Fazla İstek"
        case .apiKeyMissing:              return "Ayar Gerekli"
        case .apiKeyInvalid:              return "Geçersiz API Anahtarı"
        case .aiServiceUnavailable:       return "AI Servisi Kullanılamıyor"
        case .aiParseError:               return "Yanıt Alınamadı"
        case .cameraPermissionDenied:     return "Kamera İzni Gerekli"
        case .cameraUnavailable:          return "Kamera Kullanılamıyor"
        case .captureSessionFailed:       return "Kamera Başlatılamadı"
        case .healthKitUnavailable:       return "Apple Health Yok"
        case .healthKitPermissionDenied:  return "Health İzni Gerekli"
        case .persistenceError:           return "Kayıt Hatası"
        case .profileIncomplete:          return "Profil Eksik"
        case .unknown:                    return "Beklenmedik Hata"
        }
    }

    /// Kullanıcıya gösterilecek açıklama mesajı — teknik jargon yok
    var userFacingMessage: String {
        switch self {
        case .noInternetConnection:
            return "Wi-Fi veya mobil verine bağlı olmadığın görünüyor. Bağlantını kontrol edip tekrar dene."

        case .requestTimeout:
            return "Sunucu yanıt vermedi. İnternet bağlantın yavaş olabilir. Biraz bekleyip tekrar dene."

        case .serverError(let code):
            let isUserFault = (400..<500).contains(code)
            return isUserFault
                ? "İstek geçersiz görünüyor. Uygulamayı yeniden başlatmayı dene."
                : "Sunucuda geçici bir sorun var. Birkaç dakika sonra tekrar dene."

        case .rateLimitExceeded:
            return "Kısa sürede çok fazla analiz yapıldı. 30 saniye bekleyip tekrar dene."

        case .apiKeyMissing:
            return "Akıllı Tavsiye özelliği için OpenAI API anahtarı gerekiyor. Ayarlar'dan ekleyebilirsin."

        case .apiKeyInvalid:
            return "API anahtarı geçersiz veya süresi dolmuş. Ayarlar'dan güncel anahtarı gir."

        case .aiServiceUnavailable:
            return "AI tavsiye servisi şu an müsait değil. Yemek tanıma devam ediyor, tavsiye daha sonra alınabilir."

        case .aiParseError:
            return "Tavsiye alındı ama işlenemedi. Tekrar deneniyor..."

        case .cameraPermissionDenied:
            return "Gıda analizi için kamera erişimi gerekiyor. Ayarlar → NutriLens → Kamera'yı aç."

        case .cameraUnavailable:
            return "Bu cihazda kamera kullanılamıyor."

        case .captureSessionFailed:
            return "Kamera başlatılamadı. Uygulamayı tamamen kapatıp tekrar aç."

        case .healthKitUnavailable:
            return "Bu cihazda Apple Health bulunmuyor. Kalori takibini manuel girerek devam edebilirsin."

        case .healthKitPermissionDenied:
            return "Aktivite verisine erişmek için izin gerekiyor. Ayarlar → Gizlilik → Sağlık → NutriLens'i aç."

        case .persistenceError:
            return "Veri kaydedilemedi. Cihazında yer kalmış olabilir. Depolama alanını kontrol et."

        case .profileIncomplete(let fields):
            let fieldList = fields.joined(separator: ", ")
            return "Daha iyi tavsiyeler için profilini tamamla. Eksik bilgiler: \(fieldList)"

        case .unknown(let error):
            #if DEBUG
            return "Bilinmeyen hata (sadece Debug): \(error.localizedDescription)"
            #else
            return "Beklenmedik bir hata oluştu. Uygulama loglara kaydedildi. Tekrar deneyin."
            #endif
        }
    }

    /// Kullanıcının yapabileceği eylem
    var recoveryAction: RecoveryAction {
        switch self {
        case .noInternetConnection:       return .retry
        case .requestTimeout:             return .retry
        case .serverError(let c) where c >= 500: return .retryWithDelay(seconds: 5)
        case .rateLimitExceeded:          return .retryWithDelay(seconds: 30)
        case .apiKeyMissing, .apiKeyInvalid: return .openSettings
        case .cameraPermissionDenied:     return .openSystemSettings
        case .healthKitPermissionDenied:  return .openSystemSettings
        case .persistenceError:           return .dismiss
        default:                          return .retry
        }
    }

    /// Hata kritik mi? (Analizi tamamen durdurur mu?)
    var isCritical: Bool {
        switch self {
        case .cameraUnavailable, .captureSessionFailed: return true
        default: return false
        }
    }
}

// MARK: - RecoveryAction
enum RecoveryAction: Equatable {
    case retry                      // "Tekrar Dene" butonu
    case retryWithDelay(seconds: Int)  // X saniye sonra otomatik retry
    case openSettings               // Uygulama ayarları
    case openSystemSettings         // iOS Ayarlar.app
    case dismiss                    // Kapat
    case noAction                   // Sessiz hata (log'a yaz)
}

// MARK: - ErrorMapper
/// Teknik hata türlerini NutriLensError'a dönüştürür.
final class ErrorMapper {

    static func map(_ error: Error) -> NutriLensError {

        // URLError (ağ hataları)
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return .noInternetConnection
            case .timedOut:
                return .requestTimeout
            case .cannotFindHost, .cannotConnectToHost:
                return .serverError(code: 503)
            default:
                return .unknown(underlying: error)
            }
        }

        // HealthKitError
        if let hkError = error as? HealthKitError {
            switch hkError {
            case .notAvailableOnDevice:  return .healthKitUnavailable
            case .authorizationFailed:   return .healthKitPermissionDenied
            default:                     return .unknown(underlying: error)
            }
        }

        // AdvisorError
        if let advisorError = error as? AdvisorError {
            switch advisorError {
            case .networkUnavailable:    return .noInternetConnection
            case .apiKeyMissing:         return .apiKeyMissing
            case .rateLimitExceeded:     return .rateLimitExceeded
            case .parseError:            return .aiParseError
            case .invalidResponse:       return .aiServiceUnavailable
            }
        }

        // KeychainError
        if let keychainError = error as? KeychainError {
            switch keychainError {
            case .itemNotFound:          return .apiKeyMissing
            case .invalidData:           return .apiKeyInvalid
            default:                     return .unknown(underlying: error)
            }
        }

        // HTTP durum kodu (custom error)
        if let httpError = error as? HTTPStatusError {
            switch httpError.statusCode {
            case 401, 403: return .apiKeyInvalid
            case 429:       return .rateLimitExceeded
            case 500...599: return .serverError(code: httpError.statusCode)
            default:        return .serverError(code: httpError.statusCode)
            }
        }

        return .unknown(underlying: error)
    }
}

// MARK: - HTTPStatusError (Yardımcı)
struct HTTPStatusError: Error {
    let statusCode: Int
}

// MARK: - ErrorPresenter
/// NutriLensError'ı UIAlertController olarak sunar.
/// @MainActor → her zaman main thread'de çağrılır.
@MainActor
final class ErrorPresenter {

    /// Hatayı bir UIViewController üzerinde alert olarak göster.
    static func present(
        _ error: Error,
        on viewController: UIViewController,
        retryAction: (() -> Void)? = nil
    ) {
        let nutriError = error as? NutriLensError ?? ErrorMapper.map(error)

        // Kritik olmayan, sessiz hatalar log'a yazılır, kullanıcı rahatsız edilmez
        if nutriError.recoveryAction == .noAction {
            logError(nutriError)
            return
        }

        let alert = UIAlertController(
            title: nutriError.userFacingTitle,
            message: nutriError.userFacingMessage,
            preferredStyle: .alert
        )

        // Recovery action'a göre butonlar
        switch nutriError.recoveryAction {
        case .retry:
            if let retryAction {
                alert.addAction(UIAlertAction(title: "Tekrar Dene", style: .default) { _ in
                    retryAction()
                })
            }
            alert.addAction(UIAlertAction(title: "Tamam", style: .cancel))

        case .retryWithDelay(let seconds):
            alert.addAction(UIAlertAction(title: "Tamam", style: .default))
            // Otomatik retry — kullanıcı müdahalesi gerekmez
            if let retryAction {
                DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) {
                    retryAction()
                }
            }

        case .openSettings:
            alert.addAction(UIAlertAction(title: "Ayarları Aç", style: .default) { _ in
                // Uygulama içi ayarlar
                NotificationCenter.default.post(name: .openAppSettings, object: nil)
            })
            alert.addAction(UIAlertAction(title: "Daha Sonra", style: .cancel))

        case .openSystemSettings:
            alert.addAction(UIAlertAction(title: "iOS Ayarları", style: .default) { _ in
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            })
            alert.addAction(UIAlertAction(title: "Daha Sonra", style: .cancel))

        case .dismiss, .noAction:
            alert.addAction(UIAlertAction(title: "Tamam", style: .default))
        }

        // Haptic feedback — hata türüne göre
        let feedback = UINotificationFeedbackGenerator()
        feedback.notificationOccurred(nutriError.isCritical ? .error : .warning)

        viewController.present(alert, animated: true)
        logError(nutriError)
    }

    // MARK: - Loglama

    private static func logError(_ error: NutriLensError) {
        #if DEBUG
        print("🚨 [\(Date())] \(error.userFacingTitle): \(error)")
        #endif
        // Production'da: Firebase Crashlytics veya Sentry burada çağrılır
        // Crashlytics.crashlytics().record(error: error)
    }
}

// MARK: - Notification Names
extension Notification.Name {
    static let openAppSettings = Notification.Name("NutriLens.openAppSettings")
}

// MARK: - RetryPolicy
/// Otomatik yeniden deneme mantığı — exponential backoff.
/// Ağ isteklerinde: 1sn → 2sn → 4sn → 8sn → vazgeç.
actor RetryPolicy {

    let maxAttempts: Int
    let baseDelay: TimeInterval

    init(maxAttempts: Int = 3, baseDelay: TimeInterval = 1.0) {
        self.maxAttempts = maxAttempts
        self.baseDelay   = baseDelay
    }

    /// Bir async işlemi başarılı olana kadar yeniden dener.
    func execute<T>(
        operation: () async throws -> T,
        shouldRetry: (Error) -> Bool = { _ in true }
    ) async throws -> T {

        var lastError: Error?

        for attempt in 0..<maxAttempts {
            do {
                return try await operation()
            } catch {
                lastError = error

                // Yeniden denemeli mi?
                guard shouldRetry(error), attempt < maxAttempts - 1 else { break }

                // Exponential backoff: 1s, 2s, 4s
                let delay = baseDelay * pow(2.0, Double(attempt))
                print("⏱️ Yeniden deneniyor (\(attempt + 1)/\(maxAttempts))... \(Int(delay))s bekle")
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }

        throw lastError ?? NutriLensError.unknown(underlying: NSError(domain: "RetryPolicy", code: -1))
    }
}

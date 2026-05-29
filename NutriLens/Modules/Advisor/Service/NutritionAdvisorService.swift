//
//  NutritionAdvisorService.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//

//
//  AÇIKLAMA:
//  Bu servis, FoodPersistenceService'den gelen verilerle
//  OpenAI GPT-4o-mini API'sini birleştirerek kullanıcıya
//  kişiselleştirilmiş, bağlamsal beslenme tavsiyeleri üretir.
//
//  VERİ AKIŞI:
//  FoodItem + UserNutritionProfile
//      │
//      ├─ Cache kontrol → HIT: Anında döndür
//      │
//      ├─ MISS: Prompt oluştur → OpenAI API → Parse
//      │
//      └─ Cache'e yaz → NutritionAdvice döndür → UI
//
//  MALİYET OPTİMİZASYONU:
//  - Model: gpt-4o-mini ($0.15/1M input token — GPT-4'ten 30x ucuz)
//  - Max tokens: 400 (kısa, öz yanıtlar)
//  - Cache: Aynı sorgu tekrar API'ye gitmiyor
//  - Tahmini maliyet: ~$2/ay (1000 günlük aktif kullanıcı)
//

import Foundation

// MARK: - NutritionAdvice
/// API'den gelen tavsiyeyi temsil eden model.
/// Codable → cache'e JSON olarak yazılır.
struct NutritionAdvice: Codable {

    /// Kısa ana tavsiye başlığı (1 cümle)
    let headline: String

    /// Detaylı açıklama (2-4 cümle)
    let detail: String

    /// Önerilen akşam yemeği veya sıradaki öğün
    let suggestedMeal: String

    /// Kaçınılacak gıdalar (bu öğünden sonra)
    let avoidFoods: [String]

    /// Tavsiye edilen ek besinler/takviyeleri (protein, vit D vb.)
    let supplementTip: String?

    /// Günlük kalori hedefine olan mesafe
    let remainingCalories: Double

    /// Bu yanıtın ne kadar "kişisel" olduğu (0-100)
    /// Profil eksikse düşük, tam profille yüksek
    let personalizationScore: Int
}

// MARK: - AdvisorError
enum AdvisorError: Error, LocalizedError {
    case networkUnavailable
    case apiKeyMissing
    case rateLimitExceeded
    case invalidResponse(String)
    case parseError

    var errorDescription: String? {
        switch self {
        case .networkUnavailable:      return "İnternet bağlantısı yok."
        case .apiKeyMissing:           return "API anahtarı eksik."
        case .rateLimitExceeded:       return "Çok fazla istek. Lütfen bekleyin."
        case .invalidResponse(let m):  return "Sunucu yanıtı beklenmedik: \(m)"
        case .parseError:              return "Tavsiye verisi çözümlenemedi."
        }
    }
}

// MARK: - NutritionAdvisorService
/// Protocol ile soyutlanmış → Unit test için mock inject edilebilir.
protocol NutritionAdvisorServiceProtocol {
    func getAdvice(
        for foodItem: FoodItem,
        todaysFoods: [FoodItem],
        profile: UserNutritionProfile
    ) async throws -> NutritionAdvice
}

final class NutritionAdvisorService: NutritionAdvisorServiceProtocol {

    // MARK: - Bağımlılıklar
    let cache         = AdviceCache.shared
    let promptBuilder = NutritionPromptBuilder()
    let apiClient     = OpenAIAPIClient()
    let responseParser = AdviceResponseParser()

    // MARK: - Rate Limiting
    /// API isteklerini yavaşlatmak için: son istek zamanı
    private var lastRequestTime: Date = .distantPast
    private let minimumRequestInterval: TimeInterval = 2.0  // 2 saniyede 1 istek max

    // MARK: - Ana Metod

    /// Gıda öğesi için kişiselleştirilmiş tavsiye al.
    ///
    /// - Parameters:
    ///   - foodItem: Az önce tanınan yemek
    ///   - todaysFoods: Bugün yenen tüm öğünler (bağlam için)
    ///   - profile: Kullanıcı beslenme profili
    /// - Returns: NutritionAdvice
    func getAdvice(
        for foodItem: FoodItem,
        todaysFoods: [FoodItem],
        profile: UserNutritionProfile
    ) async throws -> NutritionAdvice {

        // ADIM 1: Günlük toplam kaloriyi hesapla
        let consumedToday = todaysFoods.reduce(0) { $0 + $1.nutrition.calories }
        let remaining     = profile.dailyCalorieTarget - consumedToday

        // ADIM 2: Cache anahtarı oluştur ve kontrol et
        let cacheKey = AdviceCache.makeKey(
            foodLabel: foodItem.rawLabel,
            consumedCalories: consumedToday,
            profile: profile
        )

        if let cached = cache.get(key: cacheKey) {
            // Cache HIT → API'ye gitme, anında döndür
            return cached
        }

        // ADIM 3: Rate limit kontrolü
        let now = Date()
        let elapsed = now.timeIntervalSince(lastRequestTime)
        if elapsed < minimumRequestInterval {
            let wait = minimumRequestInterval - elapsed
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        lastRequestTime = Date()

        // ADIM 4: Prompt oluştur
        let prompt = promptBuilder.build(
            foodItem: foodItem,
            todaysFoods: todaysFoods,
            profile: profile,
            remainingCalories: remaining
        )

        // ADIM 5: OpenAI API'ye gönder
        let rawResponse = try await apiClient.complete(prompt: prompt)

        // ADIM 6: Yanıtı parse et → NutritionAdvice
        let advice = try responseParser.parse(
            rawResponse: rawResponse,
            remainingCalories: remaining
        )

        // ADIM 7: Cache'e yaz
        cache.set(key: cacheKey, advice: advice)

        return advice
    }
}

// MARK: - NutritionPromptBuilder
/// OpenAI için dinamik prompt oluşturucu.
///
/// PROMPT MÜHENDİSLİĞİ PRENSİPLERİ:
/// 1. System prompt: Rolü ve kısıtlamaları tanımla
/// 2. Context: Kullanıcının durumu (yedikleri, hedef, kalan kalori)
/// 3. Task: Ne yapmasını istiyorsun
/// 4. Format: JSON dönsün → parse edilebilir
/// 5. Constraints: Kısa tut, gereksiz söz söyleme
final class NutritionPromptBuilder {

    func build(
        foodItem: FoodItem,
        todaysFoods: [FoodItem],
        profile: UserNutritionProfile,
        remainingCalories: Double
    ) -> String {

        let todaysSummary = buildTodaysSummary(todaysFoods)
        let restrictionText = buildRestrictionText(profile)
        let goalText = profile.nutritionGoal.rawValue

        return """
        Bir beslenme uzmanı olarak, aşağıdaki bilgilere göre kısa ve kişiselleştirilmiş bir tavsiye üret.
        Yanıtını SADECE JSON formatında ver, başka açıklama ekleme.

        ## Kullanıcı Profili
        - Hedef: \(goalText)
        - Günlük kalori hedefi: \(Int(profile.dailyCalorieTarget)) kcal
        - Kalan kalori: \(Int(max(0, remainingCalories))) kcal
        - Protein hedefi: \(Int(profile.dailyProteinTarget))g/gün
        - Diyet kısıtlamaları: \(restrictionText)

        ## Bugün Yenen Öğünler
        \(todaysSummary)

        ## Az Önce Tanınan Yemek
        - İsim: \(foodItem.displayName)
        - Kalori: \(Int(foodItem.nutrition.calories)) kcal
        - Protein: \(String(format: "%.1f", foodItem.nutrition.protein))g
        - Karbonhidrat: \(String(format: "%.1f", foodItem.nutrition.carbohydrates))g
        - Yağ: \(String(format: "%.1f", foodItem.nutrition.fat))g

        ## Görev
        Bu öğünü yemiş olan kullanıcıya:
        1. Kısa bir başlık (max 10 kelime)
        2. Kısa açıklama (max 3 cümle, Türkçe)
        3. Akşam yemeği önerisi (diyet kısıtlamalarına uygun)
        4. Kaçınılacak 2-3 gıda (bu öğünü tamamladıktan sonra)
        5. İsteğe bağlı bir takviye tavsiyesi

        ## Yanıt Formatı (kesinlikle bu JSON şeması)
        {
          "headline": "...",
          "detail": "...",
          "suggestedMeal": "...",
          "avoidFoods": ["...", "..."],
          "supplementTip": "..." veya null
        }
        """
    }

    private func buildTodaysSummary(_ foods: [FoodItem]) -> String {
        guard !foods.isEmpty else { return "- Henüz kayıt yok" }

        return foods.map { food in
            "- \(food.displayName): \(Int(food.nutrition.calories)) kcal, \(String(format: "%.1f", food.nutrition.protein))g protein"
        }.joined(separator: "\n")
    }

    private func buildRestrictionText(_ profile: UserNutritionProfile) -> String {
        let restrictions = profile.restrictions
        guard !restrictions.isEmpty else { return "Yok" }

        let allergies   = restrictions.filter { $0.isAllergy }.map { "⚠️ \($0.name)" }
        let preferences = restrictions.filter { !$0.isAllergy }.map { $0.name }

        return (allergies + preferences).joined(separator: ", ")
    }
}

// MARK: - OpenAIAPIClient
/// OpenAI REST API ile iletişim katmanı.
/// URLSession + async/await — 3rd party bağımlılık yok.
final class OpenAIAPIClient {

    // MARK: - Konfigürasyon

    private let endpoint = URL(string: "https://api.openai.com/v1/chat/completions")!

    /// API anahtarı Keychain'den gelecek (Phase 3 sonunda).
    /// ŞU AN: Info.plist'e "OPENAI_API_KEY" olarak ekle.
    /// ASLA kaynak koduna API anahtarı yazma.
    private var apiKey: String {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "OPENAI_API_KEY") as? String,
              !key.isEmpty else {
            fatalError("""
            ❌ OPENAI_API_KEY bulunamadı!
            Info.plist'e ekle:
              Key: OPENAI_API_KEY
              Value: sk-proj-...
            Veya environment variable olarak ayarla.
            """)
        }
        return key
    }

    // MARK: - URLSession

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30   // 30 saniye timeout
        config.timeoutIntervalForResource = 60
        config.httpAdditionalHeaders = [
            "Content-Type": "application/json",
            "Authorization": "Bearer \(apiKey)",
        ]
        return URLSession(configuration: config)
    }()

    // MARK: - API Çağrısı

    /// OpenAI Chat Completions API'sine istek gönderir.
    func complete(prompt: String) async throws -> String {

        // Request body
        let requestBody: [String: Any] = [
            "model": "gpt-4o-mini",      // En ucuz, hızlı model — yeterli
            "messages": [
                [
                    "role": "system",
                    "content": "Sen bir kişisel beslenme uzmanısın. Kısa, pratik ve bilimsel tavsiyeleri Türkçe verirsin. Her zaman JSON formatında yanıt verirsin."
                ],
                [
                    "role": "user",
                    "content": prompt
                ]
            ],
            "max_tokens": 400,           // Kısa yanıt → düşük maliyet
            "temperature": 0.4,          // Düşük → tutarlı, tahmin edilebilir yanıtlar
                                         // Beslenme tavsiyesi için yaratıcılık gerekmiyor
            "response_format": [         // JSON mode — parse hatası riskini azaltır
                "type": "json_object"
            ]
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody   = try JSONSerialization.data(withJSONObject: requestBody)

        let (data, response) = try await session.data(for: request)

        // HTTP durum kodu kontrolü
        if let httpResponse = response as? HTTPURLResponse {
            switch httpResponse.statusCode {
            case 200:
                break  // Başarılı
            case 429:
                throw AdvisorError.rateLimitExceeded
            case 401:
                throw AdvisorError.apiKeyMissing
            default:
                let body = String(data: data, encoding: .utf8) ?? "?"
                throw AdvisorError.invalidResponse("HTTP \(httpResponse.statusCode): \(body)")
            }
        }

        // OpenAI yanıt yapısını çöz
        guard
            let json      = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices   = json["choices"]    as? [[String: Any]],
            let message   = choices.first?["message"] as? [String: Any],
            let content   = message["content"] as? String
        else {
            throw AdvisorError.parseError
        }

        return content
    }
}

// MARK: - AdviceResponseParser
/// GPT yanıtını (JSON string) NutritionAdvice struct'ına dönüştürür.
final class AdviceResponseParser {

    func parse(rawResponse: String, remainingCalories: Double) throws -> NutritionAdvice {

        guard let data = rawResponse.data(using: .utf8) else {
            throw AdvisorError.parseError
        }

        do {
            // GPT yanıtı doğrudan JSON → aynı key isimlerini kullan
            struct GPTAdviceResponse: Decodable {
                let headline:      String
                let detail:        String
                let suggestedMeal: String
                let avoidFoods:    [String]
                let supplementTip: String?
            }

            let gptResponse = try JSONDecoder().decode(GPTAdviceResponse.self, from: data)

            return NutritionAdvice(
                headline:              gptResponse.headline,
                detail:                gptResponse.detail,
                suggestedMeal:         gptResponse.suggestedMeal,
                avoidFoods:            gptResponse.avoidFoods,
                supplementTip:         gptResponse.supplementTip,
                remainingCalories:     remainingCalories,
                personalizationScore:  95  // Tam profil ile yüksek skor
            )

        } catch {
            // Parse başarısız → fallback tavsiye döndür (app çökmesin)
            return fallbackAdvice(remainingCalories: remainingCalories)
        }
    }

    /// API veya parse hatası olursa statik bir fallback tavsiye döner.
    /// Kullanıcı boş ekran görmez — graceful degradation.
    private func fallbackAdvice(remainingCalories: Double) -> NutritionAdvice {
        NutritionAdvice(
            headline:          "Sağlıklı beslenmeye devam et!",
            detail:            "Öğünün kaydedildi. Günlük kalori hedefini takip etmeyi unutma.",
            suggestedMeal:     "Izgara tavuk, bulgur pilavı ve mevsim salatası",
            avoidFoods:        ["Şekerli içecekler", "İşlenmiş gıdalar"],
            supplementTip:     nil,
            remainingCalories: remainingCalories,
            personalizationScore: 20  // Fallback → düşük kişisellik skoru
        )
    }
}

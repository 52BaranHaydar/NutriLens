//
//  PersonaContextBuilder.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//

//
//  AÇIKLAMA:
//  OnboardingProfile'dan zengin bir "sistem promptu" oluşturur.
//  Bu prompt, OpenAI'a "Bu kullanıcı kimdir?" sorusunu yanıtlar.
//  NutritionAdvisorService bu builder'ı kullanarak kişiselleştirilmiş
//  yanıtlar üretir.
//
//  PERSONA-BASED PROMPTING NEDİR?
//  Geleneksel: Her soruda sıfırdan bağlam kur → verimsiz, pahalı
//  Persona:    Sistem promptu = kullanıcı kimliği → tüm yanıtlar filtreli
//
//  ÖRNEK ÇIKTI:
//  "Sen bir kişisel beslenme uzmanısın. Müşterinin adı Baran, 28 yaşında,
//  82kg, aktif biri. Hedefi kas yapmak. KESINLIKLE hayvansal ürün içeren
//  yiyecek önerme — vegan. Glüten alerjisi var, bu bir tıbbi zorunluluk."
//

import Foundation

// MARK: - PersonaContextBuilder
final class PersonaContextBuilder {

    // MARK: - Ana Metod

    /// OnboardingProfile → Sistem promptu
    /// Bu string, OpenAI API'ye "system" rolüyle gönderilir.
    func buildSystemPrompt(from profile: OnboardingProfile) -> String {

        let sections = [
            buildBasePersona(profile),
            buildPhysicalContext(profile),
            buildGoalContext(profile),
            buildRestrictionsContext(profile),    // ← En kritik bölüm
            buildCommunicationStyle(profile),
            buildResponseFormat()
        ]

        return sections
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    // MARK: - Bölüm Oluşturucular

    /// Temel uzman kimliği
    private func buildBasePersona(_ profile: OnboardingProfile) -> String {
        let name = profile.firstName.isEmpty ? "kullanıcı" : profile.firstName

        return """
        Sen NutriLens'in kişisel beslenme asistanısın.
        Müşterinin adı \(name).
        Yanıtların bilimsel, pratik ve kısa olacak.
        Her zaman Türkçe yanıt vereceksin.
        """
    }

    /// Fiziksel veriler — kalori hesabı için bağlam
    private func buildPhysicalContext(_ profile: OnboardingProfile) -> String {
        guard profile.weightKg > 0, profile.heightCm > 0 else { return "" }

        let sex     = profile.biologicalSex.rawValue
        let bmi     = String(format: "%.1f", profile.bmi)
        let bmiCat  = profile.bmiCategory.description
        let tdee    = Int(profile.tdee)
        let protein = Int(profile.dailyProteinTarget)

        return """
        ## Müşteri Fiziksel Profili
        - Cinsiyet: \(sex), Yaş: \(profile.ageYears)
        - Kilo: \(profile.weightKg)kg, Boy: \(profile.heightCm)cm
        - BMI: \(bmi) (\(bmiCat))
        - Günlük enerji harcaması (TDEE): ~\(tdee) kcal
        - Aktivite: \(profile.activityLevel.rawValue)
        - Günlük protein hedefi: \(protein)g
        """
    }

    /// Hedef bağlamı — tavsiyenin yönünü belirler
    private func buildGoalContext(_ profile: OnboardingProfile) -> String {
        let goal     = profile.nutritionGoal.rawValue
        let calories = Int(profile.dailyCalorieTarget)

        let goalDetail: String = {
            switch profile.nutritionGoal {
            case .weightLoss:
                return "Kalori açığı oluştur. Doyurucu, düşük kalorili öneriler yap. Şeker ve işlenmiş gıdalardan kaçındır."
            case .muscleGain:
                return "Kalori fazlası gerekli. Protein açısından zengin öneriler yap. Antrenmandan sonra karbonhidrat+protein kombinasyonu öner."
            case .maintenance:
                return "Makro dengesini koru. Çeşitli ve sürdürülebilir öneriler yap."
            case .healthyEating:
                return "Genel sağlık odaklı öneriler yap. Meyve, sebze, tam tahıl ön planda."
            }
        }()

        return """
        ## Beslenme Hedefi
        - Hedef: \(goal)
        - Günlük kalori hedefi: \(calories) kcal
        - Strateji: \(goalDetail)
        """
    }

    /// Kısıtlamalar — EN KRİTİK BÖLÜM
    /// Alerjiler tıbbi zorunluluk, tercihler esnek → AI bunu bilmeli.
    private func buildRestrictionsContext(_ profile: OnboardingProfile) -> String {
        let allergies    = profile.allergies
        let preferences  = profile.dietPreferences

        var sections: [String] = []

        if !allergies.isEmpty {
            // Allerji uyarısı kasıtlı olarak çok güçlü yazıldı.
            // Bir AI bile olsa alerjik gıda önermemeli.
            let allergyList = allergies.map { "• \($0)" }.joined(separator: "\n")
            sections.append("""
            ## ⚠️ KESİN YASAK — ALERJİLER (TIBBI ZORUNLULUK)
            Aşağıdaki gıdalar ve bunları içeren her şey KESINLIKLE önerilmeyecek.
            Bu kuralı ihlal etmek müşteriye ciddi zarar verebilir:
            \(allergyList)
            """)
        }

        if !preferences.isEmpty {
            let prefList = preferences.map { "• \($0)" }.joined(separator: "\n")
            sections.append("""
            ## Diyet Tercihleri (Esnek ama Saygılı)
            Müşteri aşağıdaki beslenme tarzını tercih ediyor.
            Bu tercihlere uygun olmayan öneriler yapma:
            \(prefList)
            """)
        }

        if sections.isEmpty {
            return """
            ## Diyet Kısıtlamaları
            Belirtilmiş bir kısıtlama yok. Çeşitli öneriler yapabilirsin.
            """
        }

        return sections.joined(separator: "\n\n")
    }

    /// Iletişim tonu — kullanıcı profiline göre ayarlanır
    private func buildCommunicationStyle(_ profile: OnboardingProfile) -> String {
        let tone: String = {
            // Genç kullanıcılara daha samimi, yaşlılara daha formal
            if profile.ageYears < 25 { return "Samimi, motive edici, emoji kullanabilirsin." }
            if profile.ageYears > 50 { return "Saygılı, sade, tıbbi jargon kullanma." }
            return "Profesyonel ama erişilebilir."
        }()

        return """
        ## İletişim Tarzı
        \(tone)
        Yanıtları maksimum 4 cümle tut — kısa ve öz.
        Doğrudan tavsiyeye geç, giriş yapma.
        """
    }

    /// JSON format zorlaması — parse edilebilir yanıt garantisi
    private func buildResponseFormat() -> String {
        return """
        ## Yanıt Formatı
        Her yanıtı aşağıdaki JSON şemasına BIREBIR uy:
        {
          "headline": "Kısa başlık (max 8 kelime)",
          "detail": "Açıklama (max 3 cümle)",
          "suggestedMeal": "Öneri (spesifik, ölçülü)",
          "avoidFoods": ["gıda1", "gıda2"],
          "supplementTip": "takviye önerisi veya null"
        }
        """
    }
}

// MARK: - NutritionAdvisorService Entegrasyonu
/// PersonaContextBuilder'ı NutritionAdvisorService'e entegre eden extension.
/// Bu extension, Phase 3'teki servisi kırmadan genişletir (Open/Closed Principle).
extension NutritionAdvisorService {

    /// Profil ile zenginleştirilmiş tavsiye al.
    /// Bu metod Phase 3'teki getAdvice'ı REPLACE eder — aynı imza, daha güçlü.
    func getAdvice(
        for foodItem: FoodItem,
        todaysFoods: [FoodItem],
        onboardingProfile: OnboardingProfile
    ) async throws -> NutritionAdvice {

        let contextBuilder = PersonaContextBuilder()
        let systemPrompt   = contextBuilder.buildSystemPrompt(from: onboardingProfile)

        // Phase 3 UserNutritionProfile'dan OnboardingProfile'a köprü
        let bridgeProfile = OnboardingProfileBridge.toNutritionProfile(onboardingProfile)

        let consumedToday = todaysFoods.reduce(0) { $0 + $1.nutrition.calories }
        let remaining     = onboardingProfile.dailyCalorieTarget - consumedToday

        // Cache key'e profil tamamlanma skoru ekle (daha iyi hit)
        let cacheKey = AdviceCache.makeKey(
            foodLabel: foodItem.rawLabel,
            consumedCalories: consumedToday,
            profile: bridgeProfile
        )

        if let cached = cache.get(key: cacheKey) { return cached }

        // Sistem promptunu zenginleştirilmiş versiyonla gönder
        let userPrompt = promptBuilder.build(
            foodItem: foodItem,
            todaysFoods: todaysFoods,
            profile: bridgeProfile,
            remainingCalories: remaining
        )

        let rawResponse = try await apiClient.completeWithPersona(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt
        )

        let advice = try responseParser.parse(
            rawResponse: rawResponse,
            remainingCalories: remaining
        )

        cache.set(key: cacheKey, advice: advice)
        return advice
    }
}

// MARK: - OpenAIAPIClient Persona Extension
extension OpenAIAPIClient {

    /// Sistem promptu + kullanıcı promptu ile API çağrısı.
    /// Bu, standart complete()'dan daha güçlü — persona enjekte eder.
    func completeWithPersona(systemPrompt: String, userPrompt: String) async throws -> String {
        let endpoint = URL(string: "https://api.openai.com/v1/chat/completions")!

        let apiKey = Bundle.main.object(forInfoDictionaryKey: "OPENAI_API_KEY") as? String ?? ""

        let requestBody: [String: Any] = [
            "model": "gpt-4o-mini",
            "messages": [
                ["role": "system", "content": systemPrompt],   // ← Persona buraya
                ["role": "user",   "content": userPrompt]
            ],
            "max_tokens": 450,
            "temperature": 0.35,           // Biraz daha deterministik — güvenlik kritik
            "response_format": ["type": "json_object"]
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json",  forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)
        request.timeoutInterval = 30

        let (data, _) = try await URLSession.shared.data(for: request)

        guard
            let json    = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = json["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else { throw AdvisorError.parseError }

        return content
    }
}

// MARK: - Model Köprüsü
/// OnboardingProfile → Phase 3 UserNutritionProfile dönüşümü.
/// Geriye dönük uyum için.
enum OnboardingProfileBridge {
    static func toNutritionProfile(_ profile: OnboardingProfile) -> UserNutritionProfile {
        let np = UserNutritionProfile()
        np.ageYears       = profile.ageYears
        np.weightKg       = profile.weightKg
        np.heightCm       = profile.heightCm
        np.isMale         = profile.biologicalSex == .male
        np.activityLevel  = profile.activityLevel
        np.nutritionGoal  = profile.nutritionGoal

        let combined = profile.allergies + profile.dietPreferences
        np.restrictions   = combined.map { DietaryRestriction(name: $0, isAllergy: profile.allergies.contains($0)) }
        return np
    }
}

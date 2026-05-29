//
//  OnboardingView.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


import SwiftUI

struct OnboardingView: View {
    @StateObject private var viewModel = OnboardingViewModel()
    
    // ViewController'daki transition'ı simüle etmek için callback ekliyoruz
    var onCompletion: () -> Void
    
    var body: some View {
        ZStack {
            // Koyu premium gradient arka plan
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.06, blue: 0.14),
                    Color(red: 0.05, green: 0.15, blue: 0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            
            VStack(spacing: 20) {
                // Üst Bar: Progress indicator ve Geri butonu
                HStack {
                    if viewModel.currentStep != .welcome {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.goToPreviousStep()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                        }
                    } else {
                        Spacer().frame(width: 44)
                    }
                    
                    Spacer()
                    
                    // Segmented Progress Bar (Tıklanabilir ve Büyük Dokunma Alanlı)
                    HStack(spacing: 6) {
                        ForEach(OnboardingStepType.allCases, id: \.self) { step in
                            ZStack {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(step.rawValue <= viewModel.currentStep.rawValue
                                          ? Color(red: 0.13, green: 0.78, blue: 0.50)
                                          : Color.white.opacity(0.2))
                                    .frame(height: 4)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.goToStep(step)
                            }
                        }
                    }
                    .frame(width: 180)
                    
                    Spacer()
                    Spacer().frame(width: 44)
                }
                .padding(.horizontal, 16)
                
                // Başlık ve Açıklama
                VStack(spacing: 8) {
                    if viewModel.currentStep != .welcome && viewModel.currentStep != .completion {
                        Text(viewModel.currentStep.emoji)
                            .font(.system(size: 40))
                    }
                    
                    Text(viewModel.currentStep.title)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.top, (viewModel.currentStep == .welcome || viewModel.currentStep == .completion) ? 20 : 0)
                    
                    Text(viewModel.currentStep.subtitle)
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .padding(.top, 10)
                
                // Kaydırılabilir Slide İçeriği
                TabView(selection: Binding(
                    get: { viewModel.currentStep },
                    set: { _ in } // Slider geçişleri engelli, sadece buton ile
                )) {
                    WelcomeSlideView(viewModel: viewModel)
                        .tag(OnboardingStepType.welcome)
                    
                    PhysicalDataSlideView(viewModel: viewModel)
                        .tag(OnboardingStepType.physicalData)
                    
                    ActivityLevelSlideView(viewModel: viewModel)
                        .tag(OnboardingStepType.activityLevel)
                    
                    NutritionGoalSlideView(viewModel: viewModel)
                        .tag(OnboardingStepType.nutritionGoal)
                    
                    RestrictionsSlideView(viewModel: viewModel)
                        .tag(OnboardingStepType.restrictions)
                    
                    CompletionSlideView(viewModel: viewModel)
                        .tag(OnboardingStepType.completion)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                
                // Hata Etiketi
                if let error = viewModel.validationError {
                    Text(error)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Color(red: 1, green: 0.4, blue: 0.4))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .transition(.opacity)
                }
                
                // Devam Et / Başlat Butonu
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    debugLogOnboarding("Button clicked. currentStep = \(viewModel.currentStep)")
                    if viewModel.currentStep == .completion {
                        debugLogOnboarding("Calling completeOnboarding and onCompletion")
                        viewModel.completeOnboarding()
                        UserDefaults.standard.set(true, forKey: "isOnboardingCompleted")
                        onCompletion()
                    } else {
                        debugLogOnboarding("Calling goToNextStep")
                        viewModel.goToNextStep()
                    }
                } label: {
                    HStack {
                        if viewModel.isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Text(viewModel.currentStep == .completion ? "🚀  NutriLens'i Başlat" : "Devam Et")
                                .font(.system(size: 17, weight: .semibold))
                        }
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color(red: 0.13, green: 0.78, blue: 0.50))
                    .cornerRadius(12)
                }
                .disabled(viewModel.isSaving)
                .opacity(viewModel.isSaving ? 0.6 : 1.0)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .onChange(of: viewModel.isCompleted) { completed in
            if completed {
                onCompletion()
            }
        }
    }
}

// MARK: - 0. Welcome Slide
struct WelcomeSlideView: View {
    @ObservedObject var viewModel: OnboardingViewModel
    
    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            
            // Premium Merkez Görsel (Kamera Tarayıcı & AI Işıltıları)
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.15),
                                Color(red: 0.05, green: 0.35, blue: 0.20).opacity(0.02)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 130, height: 130)
                    .overlay(
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.3),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.5
                            )
                    )
                    .shadow(color: Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.1), radius: 10, y: 5)
                
                Image(systemName: "camera.macro")
                    .font(.system(size: 48, weight: .light))
                    .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
                
                Image(systemName: "sparkles")
                    .font(.system(size: 20))
                    .foregroundColor(Color(red: 1.0, green: 0.82, blue: 0.34))
                    .offset(x: 30, y: -30)
            }
            .padding(.bottom, 10)
            
            Text("NutriLens ile yediklerini tarayarak\nbeslenme hedeflerine kolayca ulaş.")
                .font(.system(size: 15))
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
            
            Spacer()
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Adın nedir?")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                
                TextField("Lütfen adını yaz", text: $viewModel.firstName)
                    .font(.system(size: 16))
                    .foregroundColor(.white)
                    .padding()
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white.opacity(0.15), lineWidth: 1)
                    )
            }
            .padding(.horizontal, 24)
            
            Spacer()
        }
    }
}

// MARK: - 1. Physical Data Slide
struct PhysicalDataSlideView: View {
    @ObservedObject var viewModel: OnboardingViewModel
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Biological Sex
                VStack(alignment: .leading, spacing: 8) {
                    Text("Cinsiyet")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                    
                    HStack(spacing: 12) {
                        ForEach(BiologicalSex.allCases, id: \.self) { sex in
                            Text(sex.rawValue)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity)
                                .background(viewModel.biologicalSex == sex
                                            ? Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.2)
                                            : Color.white.opacity(0.06))
                                .cornerRadius(10)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(viewModel.biologicalSex == sex
                                                ? Color(red: 0.13, green: 0.78, blue: 0.50)
                                                : Color.white.opacity(0.1), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    viewModel.biologicalSex = sex
                                }
                        }
                    }
                }
                
                // Age Picker/Slider
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Yaş")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                        Text("\(viewModel.ageYears)")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                    }
                    Slider(value: Binding(
                        get: { Double(viewModel.ageYears) },
                        set: { viewModel.ageYears = Int($0) }
                    ), in: 13...100, step: 1)
                    .tint(Color(red: 0.13, green: 0.78, blue: 0.50))
                }
                
                // Height Slider
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Boy")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                        Text("\(Int(viewModel.heightCm)) cm")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                    }
                    Slider(value: $viewModel.heightCm, in: 100...250, step: 1)
                    .tint(Color(red: 0.13, green: 0.78, blue: 0.50))
                }
                
                // Weight Slider
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Kilo")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                        Text(String(format: "%.1f kg", viewModel.weightKg))
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                    }
                    Slider(value: $viewModel.weightKg, in: 30...200, step: 0.5)
                    .tint(Color(red: 0.13, green: 0.78, blue: 0.50))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
    }
}

// MARK: - 2. Activity Level Slide
struct ActivityLevelSlideView: View {
    @ObservedObject var viewModel: OnboardingViewModel
    
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(ActivityLevel.allCases, id: \.self) { level in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(level.rawValue)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(.white)
                            Text("Kalori Çarpanı: \(String(format: "%.3f", level.multiplier))x")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.5))
                        }
                        Spacer()
                        if viewModel.activityLevel == level {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
                                .font(.system(size: 20))
                        }
                    }
                    .padding()
                    .background(viewModel.activityLevel == level
                                ? Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.12)
                                : Color.white.opacity(0.06))
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(viewModel.activityLevel == level
                                    ? Color(red: 0.13, green: 0.78, blue: 0.50)
                                    : Color.white.opacity(0.1), lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.activityLevel = level
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - 3. Nutrition Goal Slide
struct NutritionGoalSlideView: View {
    @ObservedObject var viewModel: OnboardingViewModel
    
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(NutritionGoal.allCases, id: \.self) { goal in
                    HStack {
                        Text(goal.rawValue)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                        Spacer()
                        if viewModel.nutritionGoal == goal {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
                                .font(.system(size: 20))
                        }
                    }
                    .padding()
                    .background(viewModel.nutritionGoal == goal
                                ? Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.12)
                                : Color.white.opacity(0.06))
                    .cornerRadius(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(viewModel.nutritionGoal == goal
                                    ? Color(red: 0.13, green: 0.78, blue: 0.50)
                                    : Color.white.opacity(0.1), lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.nutritionGoal = goal
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - 4. Restrictions Slide
struct RestrictionsSlideView: View {
    @ObservedObject var viewModel: OnboardingViewModel
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Allergies
                VStack(alignment: .leading, spacing: 10) {
                    Text("🛡️ Gıda Alerjileri")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white.opacity(0.8))
                    
                    FlowLayout(items: AllergyOption.allCases) { allergy in
                        let isSelected = viewModel.selectedAllergies.contains(allergy.rawValue)
                        return Text("\(allergy.emoji) \(allergy.rawValue)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(isSelected ? Color.red.opacity(0.2) : Color.white.opacity(0.06))
                            .cornerRadius(20)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20)
                                    .stroke(isSelected ? Color.red : Color.white.opacity(0.1), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.toggleAllergy(allergy.rawValue)
                            }
                    }
                }
                
                Divider().background(Color.white.opacity(0.15))
                
                // Diet Preferences
                VStack(alignment: .leading, spacing: 10) {
                    Text("🥦 Beslenme Tercihleri")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white.opacity(0.8))
                    
                    FlowLayout(items: DietPreferenceOption.allCases) { pref in
                        let isSelected = viewModel.selectedPreferences.contains(pref.rawValue)
                        return Text("\(pref.emoji) \(pref.rawValue)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(isSelected ? Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.2) : Color.white.opacity(0.06))
                            .cornerRadius(20)
                            .overlay(
                                RoundedRectangle(cornerRadius: 20)
                                    .stroke(isSelected ? Color(red: 0.13, green: 0.78, blue: 0.50) : Color.white.opacity(0.1), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                viewModel.toggleDietPreference(pref.rawValue)
                            }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - 5. Completion Slide
struct CompletionSlideView: View {
    @ObservedObject var viewModel: OnboardingViewModel
    
    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            
            // Premium Merkez Görsel (Kutlama & Başarı Çekirdeği)
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.15),
                                Color(red: 0.05, green: 0.35, blue: 0.20).opacity(0.02)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 110, height: 110)
                    .overlay(
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.3),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.5
                            )
                    )
                    .shadow(color: Color(red: 0.13, green: 0.78, blue: 0.50).opacity(0.1), radius: 10, y: 5)
                
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44))
                    .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
            }
            .padding(.bottom, 10)
            
            Text("Harika! Profilini başarıyla oluşturduk.")
                .font(.system(size: 15))
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            
            // Sonuç Kartı
            VStack(spacing: 16) {
                Text("📊 Hesaplanan Hedeflerin")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.top, 16)
                
                HStack(spacing: 20) {
                    VStack {
                        Text("\(viewModel.caloriePreview)")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
                        Text("Günlük Kcal")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity)
                    
                    VStack {
                        Text("\(viewModel.proteinPreview)g")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(Color(red: 0.40, green: 0.60, blue: 1.00))
                        Text("Günlük Protein")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity)
                    
                    VStack {
                        Text(viewModel.bmiPreview)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                        Text("Vücut Kitle İndeksi")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .background(Color.white.opacity(0.06))
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .padding(.horizontal, 24)
            
            Spacer()
        }
    }
}

// MARK: - FlowLayout Helper (For wrapping tags)
struct FlowLayout<Data: Hashable, Content: View>: View {
    let items: [Data]
    let content: (Data) -> Content
    
    @State private var totalHeight = CGFloat.zero
    
    var body: some View {
        VStack {
            GeometryReader { geometry in
                self.generateContent(in: geometry)
            }
        }
        .frame(height: totalHeight)
    }
    
    private func generateContent(in g: GeometryProxy) -> some View {
        var width = CGFloat.zero
        var height = CGFloat.zero
        
        return ZStack(alignment: .topLeading) {
            ForEach(self.items, id: \.self) { item in
                self.content(item)
                    .padding([.horizontal, .vertical], 4)
                    .alignmentGuide(.leading, computeValue: { d in
                        if (abs(width - d.width) > g.size.width) {
                            width = 0
                            height -= d.height
                        }
                        let result = width
                        if item == self.items.last! {
                            width = 0 // son element
                        } else {
                            width -= d.width
                        }
                        return result
                    })
                    .alignmentGuide(.top, computeValue: { d in
                        let result = height
                        if item == self.items.last! {
                            height = 0 // son element
                        }
                        return result
                    })
            }
        }
        .background(viewHeightReader($totalHeight))
    }
    
    private func viewHeightReader(_ binding: Binding<CGFloat>) -> some View {
        return GeometryReader { geometry -> Color in
            let rect = geometry.frame(in: .local)
            DispatchQueue.main.async {
                binding.wrappedValue = rect.size.height
            }
            return .clear
        }
    }
}

struct OnboardingView_Previews: PreviewProvider {
    static var previews: some View {
        OnboardingView(onCompletion: {})
    }
}

fileprivate func debugLogOnboarding(_ message: String) {
    let logMessage = "[\(Date())] \(message)\n"
    let fileURL = URL(fileURLWithPath: "/Users/baran/Desktop/Proje/onboarding_debug.log")
    if let fileHandle = try? FileHandle(forWritingTo: fileURL) {
        fileHandle.seekToEndOfFile()
        if let data = logMessage.data(using: .utf8) {
            fileHandle.write(data)
        }
        fileHandle.closeFile()
    } else {
        try? logMessage.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}

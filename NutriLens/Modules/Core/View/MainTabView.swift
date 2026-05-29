//
//  MainTabView.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  Uygulamanın ana root navigasyon katmanı.
//  Kullanıcının onboarding tamamlayıp tamamlamadığını SwiftData üzerinden kontrol eder:
//  - Tamamlamadıysa: OnboardingView gösterilir.
//  - Tamamladıysa: Yemek Tara (Kamera) ve Sağlık Paneli (Health Dashboard) sekmeleri gösterilir.
//

import SwiftUI

struct MainTabView: View {
    @AppStorage("isOnboardingCompleted") private var isOnboardingCompleted: Bool = false
    @State private var isLoading: Bool = true
    
    var body: some View {
        let _ = debugLogOnboarding("MainTabView body evaluated. isLoading = \(isLoading), isOnboardingCompleted = \(isOnboardingCompleted)")
        return Group {
            if isLoading {
                ZStack {
                    Color(red: 0.06, green: 0.06, blue: 0.12)
                        .ignoresSafeArea()
                    
                    VStack(spacing: 16) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.2)
                        
                        Text("NutriLens Yükleniyor...")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
            } else if !isOnboardingCompleted {
                OnboardingView {
                    debugLogOnboarding("onCompletion called in MainTabView callback")
                    isOnboardingCompleted = true
                }
            } else {
                TabView {
                    CameraView()
                        .tabItem {
                            Label("Yemek Tara", systemImage: "camera.fill")
                        }
                    
                    HealthDashboardView()
                        .tabItem {
                            Label("Sağlık Paneli", systemImage: "heart.text.square.fill")
                        }
                }
                .tint(Color(red: 0.13, green: 0.78, blue: 0.50))
                .onAppear {
                    configureTabBarAppearance()
                }
            }
        }
        .task {
            // SwiftData'dan onboarding tamamlanma durumunu kontrol et
            let completed = await OnboardingPersistenceService.shared.isOnboardingCompleted()
            
            // UI thread'de güncelle
            await MainActor.run {
                if completed {
                    self.isOnboardingCompleted = true
                }
                self.isLoading = false
            }
        }
    }
    
    private func configureTabBarAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        
        // Koyu premium tema renkleri
        appearance.backgroundColor = UIColor(red: 0.08, green: 0.08, blue: 0.14, alpha: 0.95)
        
        // Seçili ve seçili olmayan ikon renkleri
        appearance.stackedLayoutAppearance.selected.iconColor = UIColor(red: 0.13, green: 0.78, blue: 0.50, alpha: 1)
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [
            .foregroundColor: UIColor(red: 0.13, green: 0.78, blue: 0.50, alpha: 1)
        ]
        appearance.stackedLayoutAppearance.normal.iconColor = UIColor.white.withAlphaComponent(0.4)
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = [
            .foregroundColor: UIColor.white.withAlphaComponent(0.4)
        ]
        
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }
}

struct MainTabView_Previews: PreviewProvider {
    static var previews: some View {
        MainTabView()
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

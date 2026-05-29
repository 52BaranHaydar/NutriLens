//
//  HealthDashboardView.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



import SwiftUI
import Charts

struct HealthDashboardView: View {
    @StateObject private var balanceService = CalorieBalanceService()
    @StateObject private var insightsViewModel = InsightsDashboardViewModel()
    
    var body: some View {
        NavigationView {
            ZStack {
                Color(red: 0.06, green: 0.06, blue: 0.12)
                    .ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 20) {
                        // 1. HealthKit Durum Banner'ı
                        HealthKitStatusBanner(status: balanceService.healthKitStatus)
                            .padding(.horizontal, 16)
                        
                        // 2. Dairesel Kalori Halkası (Merkez)
                        CalorieProgressRingView(balance: balanceService.todayBalance, isLoading: balanceService.isLoading)
                            .padding(.top, 10)
                        
                        // 3. Durum Açıklama Metni
                        Text(balanceService.todayBalance.statusMessage)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        
                        // 4. Makro Dağılım Kartı
                        if let macros = insightsViewModel.todayMacros {
                            MacroBreakdownChartView(
                                protein: macros.protein,
                                carbohydrates: macros.carbohydrates,
                                fat: macros.fat
                            )
                            .padding(.horizontal, 16)
                        } else {
                            VStack(spacing: 8) {
                                Text("Makro Bilgisi")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                Text("Bugün henüz yemek kaydedilmemiş.")
                                    .font(.subheadline)
                                    .foregroundColor(.white.opacity(0.5))
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.white.opacity(0.05))
                            .cornerRadius(16)
                            .padding(.horizontal, 16)
                        }
                        
                        // 5. Haftalık Kalori Tüketimi
                        if let weeklyChartData = insightsViewModel.weeklyChartData {
                            WeeklyBarChartView(data: weeklyChartData)
                                .padding(.horizontal, 16)
                        }
                        
                        // 6. Haftalık Aktif Enerji Grafiği (HealthKit)
                        if !insightsViewModel.weeklyEnergyTrend.isEmpty {
                            CalorieTrendLineView(
                                weeklyData: insightsViewModel.weeklyEnergyTrend,
                                target: insightsViewModel.dailyTarget
                            )
                            .padding(.horizontal, 16)
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("Sağlık Paneli")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task {
                            await refreshAllData()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
                    }
                }
            }
            .task {
                await setupAndLoad()
            }
        }
        .navigationViewStyle(.stack)
    }
    
    private func setupAndLoad() async {
        await balanceService.setupHealthKit()
        await refreshAllData()
    }
    
    private func refreshAllData() async {
        let profile = OnboardingProfile() // SwiftData fallback/varsayılan profil
        await balanceService.refreshBalance(profile: profile)
        await insightsViewModel.loadData()
    }
}

// MARK: - HealthKitStatusBanner
struct HealthKitStatusBanner: View {
    let status: HealthKitAuthorizationStatus
    
    var body: some View {
        if status == .restricted || (status == .notAvailable && ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == nil) {
            EmptyView()
        } else {
            HStack(spacing: 12) {
                Text(emojiForStatus)
                    .font(.system(size: 24))
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(titleForStatus)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    Text(messageForStatus)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                }
                
                Spacer()
                
                if showConnectButton {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("Bağla")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.08))
                            .cornerRadius(12)
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05))
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
    }
    
    private var emojiForStatus: String {
        switch status {
        case .available: return "💚"
        case .notDetermined: return "⌚"
        case .denied: return "⚠️"
        default: return "ℹ️"
        }
    }
    
    private var titleForStatus: String {
        switch status {
        case .available: return "Apple Health Bağlı"
        case .notDetermined: return "Apple Health Bağlantısı"
        case .denied: return "Sağlık İzni Devre Dışı"
        default: return "Sağlık Servisi"
        }
    }
    
    private var messageForStatus: String {
        switch status {
        case .available: return "Egzersiz ve aktif yakım verileri senkronize."
        case .notDetermined: return "Watch/Health verilerinle daha iyi tavsiyeler al."
        case .denied: return "Aktivite verileri senkronize edilemiyor."
        default: return "Bu cihazda HealthKit desteklenmiyor."
        }
    }
    
    private var showConnectButton: Bool {
        status == .notDetermined || status == .denied
    }
}

// MARK: - CalorieProgressRingView
struct CalorieProgressRingView: View {
    let balance: NetCalorieBalance
    let isLoading: Bool
    
    var body: some View {
        ZStack {
            // Outer Background Circle
            Circle()
                .stroke(Color.white.opacity(0.06), lineWidth: 20)
                .frame(width: 220, height: 220)
            
            // Outer Ring: Consumed progress (Green)
            Circle()
                .trim(from: 0.0, to: CGFloat(balance.consumptionProgress))
                .stroke(
                    Color(red: 0.13, green: 0.78, blue: 0.50),
                    style: StrokeStyle(lineWidth: 20, lineCap: .round)
                )
                .frame(width: 220, height: 220)
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.8), value: balance.consumptionProgress)
            
            // Inner Background Circle
            if balance.hasHealthKitData {
                Circle()
                    .stroke(Color.white.opacity(0.06), lineWidth: 16)
                    .frame(width: 172, height: 172)
                
                // Inner Ring: Active burn progress (Orange)
                let burnProgress = balance.dailyCalorieTarget > 0 ? balance.activeEnergyBurned / balance.dailyCalorieTarget : 0
                Circle()
                    .trim(from: 0.0, to: CGFloat(min(1.0, burnProgress)))
                    .stroke(
                        Color(red: 1.0,  green: 0.58, blue: 0.20),
                        style: StrokeStyle(lineWidth: 16, lineCap: .round)
                    )
                    .frame(width: 172, height: 172)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.8), value: burnProgress)
            }
            
            // Text values inside
            VStack(spacing: 4) {
                Text("\(Int(balance.consumedCalories))")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                
                Text("/ \(Int(balance.dailyCalorieTarget)) kcal")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))
                
                if balance.hasHealthKitData && balance.activeEnergyBurned > 0 {
                    HStack(spacing: 4) {
                        Text("🏃")
                        Text("+\(Int(balance.activeEnergyBurned)) kcal")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(red: 1.0,  green: 0.58, blue: 0.20))
                    }
                    .padding(.top, 4)
                }
            }
        }
        .frame(width: 240, height: 240)
        .opacity(isLoading ? 0.6 : 1.0)
        .overlay(
            Group {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                }
            }
        )
    }
}

struct HealthDashboardView_Previews: PreviewProvider {
    static var previews: some View {
        HealthDashboardView()
    }
}

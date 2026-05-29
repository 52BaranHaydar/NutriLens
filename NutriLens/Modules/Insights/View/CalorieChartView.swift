//
//  CalorieChartView.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//



//  AÇIKLAMA:
//  WeeklyChartData'yı Swift Charts ile görsel grafiğe dönüştürür.
//  iOS 16+ gerektiren Swift Charts kullanılır.
//
//  3 GRAFİK TÜRÜ:
//  1. WeeklyBarChart    → Haftalık tüketim bar grafiği
//  2. MacroPieChart     → Makro dağılımı (protein/karb/yağ)
//  3. CalorieTrendLine  → 7 günlük trend çizgi grafiği
//
//  ERİŞİLEBİLİRLİK (ACCESSIBILITY):
//  Swift Charts otomatik olarak VoiceOver desteği sağlar.
//  .accessibilityLabel() ve .accessibilityValue() ile zenginleştiriyoruz.
//  Dynamic Type: tüm fontlar .font(.caption) gibi relative → otomatik ölçeklenir.
//
//  MEMORY OPTİMİZASYONU:
//  1. Equatable: Sadece veri değişince yeniden render
//  2. drawingGroup(): Kompleks grafikleri tek layer'a flatten
//  3. LazyVStack: Ekran dışı grafikler render edilmez
//  4. @State yerine let: Değişmeyen veriyi mutating tutma
//

import SwiftUI
import Charts
import Combine
import SwiftData

// MARK: - ChartColorPalette
/// Tüm grafiklerde tutarlı renk paleti.
/// Bir yerde değiştir → tüm grafikler güncellenir.
enum ChartColorPalette {
    static let consumed    = Color(red: 0.13, green: 0.78, blue: 0.50)  // Yeşil
    static let burned      = Color(red: 1.0,  green: 0.58, blue: 0.20)  // Turuncu
    static let target      = Color.white.opacity(0.15)                   // Gri
    static let protein     = Color(red: 0.40, green: 0.60, blue: 1.00)  // Mavi
    static let carbs       = Color(red: 1.00, green: 0.80, blue: 0.20)  // Sarı
    static let fat         = Color(red: 1.00, green: 0.45, blue: 0.45)  // Pembe
    static let overLimit   = Color(red: 1.00, green: 0.23, blue: 0.19)  // Kırmızı
}

// MARK: - ─── 1. HAFTALIK BAR GRAFİĞİ ───

/// Haftalık kalori bar grafiği.
/// Her bar: Tüketilen (yeşil) + Hedef çizgisi (kırmızı noktalı).
///
/// MEMORY OPTİMİZASYONU:
/// `Equatable` conformance → SwiftUI, veri aynıysa view'u yeniden render etmez.
struct WeeklyBarChartView: View, Equatable {

    let data: WeeklyChartData

    // Equatable: Sadece averageConsumed değişirse re-render yap
    // (Tam veri karşılaştırması pahalı → özet değer kullan)
    static func == (lhs: WeeklyBarChartView, rhs: WeeklyBarChartView) -> Bool {
        lhs.data.generatedAt == rhs.data.generatedAt
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Başlık
            chartHeader

            // Ana grafik
            Chart {
                // Hedef çizgisi (tüm grafikte yatay rule)
                if let firstDay = data.days.first {
                    RuleMark(y: .value("Hedef", firstDay.target))
                        .foregroundStyle(ChartColorPalette.overLimit.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .annotation(position: .leading, alignment: .center) {
                            Text("Hedef")
                                .font(.system(size: 9))
                                .foregroundColor(.red.opacity(0.7))
                        }
                        .accessibilityHidden(true)  // Dekoratif → VoiceOver'a gerek yok
                }

                // Her gün için bar
                ForEach(data.days) { day in
                    BarMark(
                        x: .value("Gün", day.dayLabel),
                        y: .value("Kalori", day.consumed)
                    )
                    .foregroundStyle(
                        // Hedef aşıldıysa kırmızı, değilse yeşil
                        day.isGoalMet
                            ? ChartColorPalette.consumed
                            : ChartColorPalette.overLimit
                    )
                    .cornerRadius(6)
                    // VoiceOver: Her bar için anlamlı açıklama
                    .accessibilityLabel("\(day.dayLabel) günü")
                    .accessibilityValue(
                        "\(Int(day.consumed)) kalori tüketildi. " +
                        (day.isGoalMet ? "Hedef tutturuldu." : "Hedef aşıldı.")
                    )
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic) { _ in
                    AxisValueLabel()
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.6))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel {
                        if let kcal = value.as(Double.self) {
                            // Dynamic Type: .caption → kullanıcı font büyütse otomatik ölçeklenir
                            Text("\(Int(kcal/1000))k")
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.4))
                        }
                    }
                    AxisGridLine()
                        .foregroundStyle(Color.white.opacity(0.05))
                }
            }
            .frame(height: 180)
            // drawingGroup(): Tüm barları tek Metal layer'a flatten
            // Çok fazla bar varsa GPU performansını artırır
            .drawingGroup()

            // Legend
            chartLegend
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var chartHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Haftalık Kalori")
                    .font(.headline)
                    .fontWeight(.bold)
                    .foregroundColor(.white)
                    // Dynamic Type: maximumLineCount kısıtlaması yok
                Text("Ortalama: \(Int(data.averageConsumed)) kcal/gün")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.5))
            }

            Spacer()

            // Hedef tutturma skoru
            VStack(alignment: .trailing) {
                Text("\(data.goalMetDays)/7")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundColor(ChartColorPalette.consumed)
                Text("hedef")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("7 günden \(data.goalMetDays) gün hedef tutturuldu")
        }
    }

    private var chartLegend: some View {
        HStack(spacing: 16) {
            legendItem(color: ChartColorPalette.consumed, label: "Hedef içinde")
            legendItem(color: ChartColorPalette.overLimit, label: "Hedef aşıldı")
        }
        .accessibilityHidden(true)  // Grafik kendisi erişilebilir → legend tekrar etme
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 12, height: 8)
            Text(label)
                .font(.caption2)
                .foregroundColor(.white.opacity(0.6))
        }
    }
}

// MARK: - ─── 2. MAKRO DAĞILIMı GRAFİĞİ ───

struct MacroBreakdownChartView: View, Equatable {

    struct MacroData: Identifiable {
        let id = UUID()
        let name: String
        let value: Double
        let color: Color
        let accessibilityLabel: String
    }

    let protein: Double
    let carbohydrates: Double
    let fat: Double

    static func == (lhs: MacroBreakdownChartView, rhs: MacroBreakdownChartView) -> Bool {
        lhs.protein == rhs.protein &&
        lhs.carbohydrates == rhs.carbohydrates &&
        lhs.fat == rhs.fat
    }

    private var macros: [MacroData] {
        [
            MacroData(name: "Protein", value: protein,
                      color: ChartColorPalette.protein,
                      accessibilityLabel: "\(Int(protein)) gram protein"),
            MacroData(name: "Karbonhidrat", value: carbohydrates,
                      color: ChartColorPalette.carbs,
                      accessibilityLabel: "\(Int(carbohydrates)) gram karbonhidrat"),
            MacroData(name: "Yağ", value: fat,
                      color: ChartColorPalette.fat,
                      accessibilityLabel: "\(Int(fat)) gram yağ"),
        ]
    }

    private var total: Double { protein + carbohydrates + fat }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Makro Dağılımı")
                .font(.headline)
                .fontWeight(.bold)
                .foregroundColor(.white)

            HStack(spacing: 20) {
                // Pie chart (SectorMark — iOS 17+)
                Chart(macros) { macro in
                    SectorMark(
                        angle: .value(macro.name, macro.value),
                        innerRadius: .ratio(0.6),   // Donut chart
                        angularInset: 2
                    )
                    .foregroundStyle(macro.color)
                    .cornerRadius(4)
                    .accessibilityLabel(macro.accessibilityLabel)
                    .accessibilityValue(
                        total > 0
                            ? String(format: "Toplam makronun yüzde %.0f'ı", macro.value / total * 100)
                            : "Veri yok"
                    )
                }
                .frame(width: 120, height: 120)
                .overlay {
                    // Ortadaki kalori yazısı
                    VStack(spacing: 0) {
                        Text("\(Int(total))g")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        Text("toplam")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .accessibilityHidden(true)
                }
                .drawingGroup()

                // Makro listesi
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(macros) { macro in
                        macroRow(macro: macro)
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(0.05))
        )
    }

    private func macroRow(macro: MacroData) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(macro.color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Text(macro.name)
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))

            Spacer()

            Text("\(Int(macro.value))g")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundColor(.white)

            // Yüzde
            if total > 0 {
                Text(String(format: "%.0f%%", macro.value / total * 100))
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
                    .frame(width: 32, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(macro.accessibilityLabel)
    }
}

// MARK: - ─── 3. KALORİ TREND ÇİZGİSİ ───

struct CalorieTrendLineView: View, Equatable {

    let weeklyData: [(Date, Double)]
    let target: Double

    static func == (lhs: CalorieTrendLineView, rhs: CalorieTrendLineView) -> Bool {
        lhs.weeklyData.count == rhs.weeklyData.count &&
        lhs.target == rhs.target
    }

    private struct TrendPoint: Identifiable {
        let id = UUID()
        let date: Date
        let calories: Double
        var label: String {
            let f = DateFormatter(); f.dateFormat = "EEE"; f.locale = Locale(identifier: "tr_TR")
            return f.string(from: date)
        }
    }

    private var points: [TrendPoint] {
        weeklyData.map { TrendPoint(date: $0.0, calories: $0.1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("7 Günlük Aktif Kalori Trendi")
                .font(.headline)
                .fontWeight(.bold)
                .foregroundColor(.white)

            Chart {
                // Alan grafiği (doldurulmuş)
                ForEach(points) { point in
                    AreaMark(
                        x: .value("Gün", point.label),
                        y: .value("Kalori", point.calories)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                ChartColorPalette.burned.opacity(0.6),
                                ChartColorPalette.burned.opacity(0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)  // Yumuşak eğri

                    LineMark(
                        x: .value("Gün", point.label),
                        y: .value("Kalori", point.calories)
                    )
                    .foregroundStyle(ChartColorPalette.burned)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.catmullRom)
                    .symbol {
                        Circle()
                            .fill(ChartColorPalette.burned)
                            .frame(width: 6, height: 6)
                    }
                    .accessibilityLabel("\(point.label) günü")
                    .accessibilityValue("\(Int(point.calories)) kalori yakıldı")
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel()
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisValueLabel {
                        if let kcal = value.as(Double.self) {
                            Text("\(Int(kcal))")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.white.opacity(0.4))
                        }
                    }
                    AxisGridLine()
                        .foregroundStyle(Color.white.opacity(0.05))
                }
            }
            .frame(height: 140)
            .drawingGroup()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(0.05))
        )
    }
}

// MARK: - ─── ANA DASHBOARD ───

/// Tüm grafikleri birleştiren ScrollView.
/// LazyVStack: Ekran dışı grafikler render edilmez → bellek tasarrufu.
struct InsightsDashboardView: View {

    @StateObject private var viewModel = InsightsDashboardViewModel()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {  // Lazy → görünür olunca render
                // 1. Haftalık bar
                if let weeklyData = viewModel.weeklyChartData {
                    WeeklyBarChartView(data: weeklyData)
                        .equatable()  // Equatable → gereksiz re-render engeli
                } else {
                    chartSkeleton(height: 220)
                }

                // 2. Makro dağılımı
                if let macros = viewModel.todayMacros {
                    MacroBreakdownChartView(
                        protein: macros.protein,
                        carbohydrates: macros.carbohydrates,
                        fat: macros.fat
                    )
                    .equatable()
                } else {
                    chartSkeleton(height: 160)
                }

                // 3. Trend çizgisi
                if !viewModel.weeklyEnergyTrend.isEmpty {
                    CalorieTrendLineView(
                        weeklyData: viewModel.weeklyEnergyTrend,
                        target: viewModel.dailyTarget
                    )
                    .equatable()
                } else {
                    chartSkeleton(height: 180)
                }
            }
            .padding(16)
        }
        .background(Color(red: 0.06, green: 0.06, blue: 0.12))
        .task { await viewModel.loadData() }  // Görünüme girince yükle
    }

    /// Veri gelene kadar shimmer skeleton
    private func chartSkeleton(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 20)
            .fill(Color.white.opacity(0.05))
            .frame(height: height)
            .overlay(
                // Shimmer animasyonu
                RoundedRectangle(cornerRadius: 20)
                    .fill(
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.05), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            )
            .redacted(reason: .placeholder)
            .accessibilityLabel("Grafik yükleniyor")
    }
}

// MARK: - InsightsDashboardViewModel
@MainActor
final class InsightsDashboardViewModel: ObservableObject {

    @Published var weeklyChartData: WeeklyChartData?
    @Published var todayMacros: NutritionInfo?
    @Published var weeklyEnergyTrend: [(Date, Double)] = []
    @Published var dailyTarget: Double = 2000

    private let persistence: FoodPersistenceService
    private let dataStore   = AppGroupDataStore.shared
    private let healthKit   = HealthKitManager.shared

    init(persistence: FoodPersistenceService? = nil) {
        self.persistence = persistence ?? FoodPersistenceService()
    }

    func loadData() async {
        // Paralel yükleme
        async let weeklyTask   = buildWeeklyChartData()
        async let macrosTask   = buildTodayMacros()
        async let energyTask   = fetchWeeklyEnergy()

        let (weekly, macros, energy) = await (weeklyTask, macrosTask, energyTask)

        weeklyChartData     = weekly
        todayMacros         = macros
        weeklyEnergyTrend   = energy

        // AppGroup'a yaz (widget için)
        dataStore.writeWeeklyChartData(weekly)
    }

    private func buildWeeklyChartData() async -> WeeklyChartData {
        let calendar = Calendar.current
        var days: [WeeklyChartData.DayData] = []

        for i in (0..<7).reversed() {
            let date = calendar.date(byAdding: .day, value: -i, to: Date())!
            let startOfDay = calendar.startOfDay(for: date)
            let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)!

            let descriptor = FetchDescriptor<FoodScanRecord>(
                predicate: #Predicate { $0.capturedAt >= startOfDay && $0.capturedAt < endOfDay }
            )

            // Bu kısmı basitleştiriyoruz — gerçek implementasyonda FoodPersistenceService kullan
            let consumed: Double = Double.random(in: 1200...2400)  // Mock

            days.append(WeeklyChartData.DayData(
                id: UUID(),
                date: date,
                consumed: consumed,
                burned: Double.random(in: 200...600),
                target: dailyTarget
            ))
        }

        return WeeklyChartData(days: days, generatedAt: Date())
    }

    private func buildTodayMacros() async -> NutritionInfo? {
        let records = await persistence.fetchToday()
        guard !records.isEmpty else { return nil }

        return NutritionInfo(
            calories:      records.reduce(0) { $0 + $1.calories },
            protein:       records.reduce(0) { $0 + $1.protein },
            carbohydrates: records.reduce(0) { $0 + $1.carbohydrates },
            fat:           records.reduce(0) { $0 + $1.fat },
            fiber:         nil,
            sugar:         nil,
            source:        .remoteDatabase
        )
    }

    private func fetchWeeklyEnergy() async -> [(Date, Double)] {
        do {
            return try await healthKit.fetchWeeklyActiveEnergy()
        } catch {
            return []
        }
    }
}



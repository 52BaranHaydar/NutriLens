//
//  NutriLensWidget.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


//  NutriLensWidget.swift
//  NutriLensWidget — WidgetKit Extension
//
//  AÇIKLAMA:
//  Ana uygulamadan BAĞIMSIZ çalışan Widget extension.
//  Kendi process'i var, kendi hafızası var.
//  AppGroup üzerinden ana uygulamanın verisini okur.
//
//  WİDGET YAŞAM DÖNGÜSÜ:
//  1. iOS Widget'ı görüntülemek ister
//  2. TimelineProvider.getTimeline() çağrılır (background)
//  3. Provider, AppGroup'tan veri okur
//  4. TimelineEntry listesi döndürülür (her entry = bir UI anı)
//  5. iOS, saatine gelince ilgili entry'yi gösterir
//  6. Son entry'nin zamanı gelince getTimeline() tekrar çağrılır
//
//  BACKGROUND UPDATE SINIRI:
//  iOS, widget'ı sık güncellemez (pil tasarrufu).
//  Çözüm: Ana uygulama yeni veri gelince
//  WidgetCenter.shared.reloadTimelines() çağırır.
//  Bu "push" modeli → iOS'un "pull" limitini aşar.
//
//  FALLBACK MEKANİZMASI:
//  AppGroup verisi yok → placeholder göster + "Uygulamayı aç" mesajı
//  AppGroup verisi eski (>2 saat) → "Veri güncel olmayabilir" uyarısı
//

#if WIDGET
import WidgetKit
import SwiftUI

// MARK: - ─── TIMELINE ENTRY ───

/// Bir widget görüntüsünü temsil eden zaman damgalı veri noktası.
/// WidgetKit bu entry'yi belirli bir zamanda gösterir.
struct CalorieEntry: TimelineEntry {
    let date: Date              // Bu entry'nin gösterileceği zaman
    let snapshot: WidgetSnapshot
    let entryType: EntryType

    enum EntryType {
        case live          // Gerçek veri
        case placeholder   // İlk yükleme / preview
        case stale         // Eski veri (>2 saat)
        case noData        // Hiç veri yok
    }

    /// Placeholder entry — widget gallery önizlemesi için
    static var placeholder: CalorieEntry {
        CalorieEntry(
            date: Date(),
            snapshot: .placeholder,
            entryType: .placeholder
        )
    }
}

// MARK: - ─── TIMELINE PROVIDER ───

/// WidgetKit'in veri motorudur.
/// iOS bu provider'a "şimdi ne göstereyim?" diye sorar.
struct NutriLensTimelineProvider: TimelineProvider {

    // MARK: - Placeholder (Hızlı önizleme)
    /// Widget gallery'de görünen statik önizleme.
    /// Gerçek veri beklenmez — hızlı olmalı.
    func placeholder(in context: Context) -> CalorieEntry {
        .placeholder
    }

    // MARK: - Snapshot (Anlık görüntü)
    /// Widget'ın "şu an" görünümü için çağrılır.
    /// Hızlı döndürmek önemli — iOS 2 saniye bekler, sonra vazgeçer.
    func getSnapshot(in context: Context, completion: @escaping (CalorieEntry) -> Void) {
        let store    = AppGroupDataStore.shared
        let snapshot = store.readWidgetSnapshot() ?? .placeholder

        let entry = CalorieEntry(
            date: Date(),
            snapshot: snapshot,
            entryType: context.isPreview ? .placeholder : .live
        )

        completion(entry)
    }

    // MARK: - Timeline (Zaman Çizelgesi)
    /// Gelecekteki widget durumlarını planlar.
    ///
    /// STRATEJİMİZ:
    /// - Şu anki veriyi hemen göster
    /// - 1 saat sonrası için "stale" entry ekle (eski veri uyarısı)
    /// - Policy: .atEnd → son entry gösterilince tekrar çağır
    func getTimeline(in context: Context, completion: @escaping (Timeline<CalorieEntry>) -> Void) {
        let store = AppGroupDataStore.shared

        // AppGroup'tan veri oku
        let snapshot = store.readWidgetSnapshot()
        let lastUpdate = store.lastUpdateTime()

        var entries: [CalorieEntry] = []
        let now = Date()

        // ENTRY 1: Şu anki gerçek veri
        if let snapshot {
            let isStale = lastUpdate.map { now.timeIntervalSince($0) > 7200 } ?? true  // 2 saat

            entries.append(CalorieEntry(
                date: now,
                snapshot: snapshot,
                entryType: isStale ? .stale : .live
            ))

        } else {
            // Hiç veri yok → fallback
            entries.append(CalorieEntry(
                date: now,
                snapshot: .noData,
                entryType: .noData
            ))
        }

        // ENTRY 2: 1 saat sonrası için stale entry
        // Bu entry gösterilince iOS tekrar getTimeline çağırır
        let refreshDate = Calendar.current.date(byAdding: .hour, value: 1, to: now)!
        entries.append(CalorieEntry(
            date: refreshDate,
            snapshot: snapshot ?? .noData,
            entryType: .stale
        ))

        // Policy: .atEnd → Son entry'den sonra timeline yenilenir
        // Bu sıklık iOS'un pil politikasına uygun
        let timeline = Timeline(entries: entries, policy: .atEnd)
        completion(timeline)
    }
}

// MARK: - ─── WİDGET GÖRÜNÜMLERI ───

// MARK: SmallCalorieWidgetView (systemSmall — 2x2)
/// Küçük widget: Dairesel progress + kalan kalori
struct SmallCalorieWidgetView: View {
    let entry: CalorieEntry

    var body: some View {
        ZStack {
            // Arka plan
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.06, blue: 0.14),
                    Color(red: 0.05, green: 0.15, blue: 0.10),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 6) {
                // Dairesel progress ring
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.1), lineWidth: 8)

                    Circle()
                        .trim(from: 0, to: entry.snapshot.progress)
                        .stroke(
                            Color(red: 0.13, green: 0.78, blue: 0.50),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.8), value: entry.snapshot.progress)

                    VStack(spacing: 0) {
                        Text("\(Int(entry.snapshot.consumedCalories))")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            // Dynamic Type desteği: minimumScaleFactor küçük font'ta okunabilirlik sağlar
                            .minimumScaleFactor(0.6)

                        Text("kcal")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
                .frame(width: 80, height: 80)
                // Erişilebilirlik: VoiceOver için açıklama
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Günlük kalori ilerlemesi")
                .accessibilityValue("\(Int(entry.snapshot.progress * 100)) yüzde tamamlandı. \(Int(entry.snapshot.consumedCalories)) kcal tüketildi.")

                // Kalan kalori
                Text("\(Int(entry.snapshot.remainingCalories)) kcal kaldı")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.white.opacity(0.8))
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel("\(Int(entry.snapshot.remainingCalories)) kalori kaldı")

                // Stale uyarısı
                if entry.entryType == .stale {
                    Text("⚠️ Güncelleniyor...")
                        .font(.system(size: 8))
                        .foregroundColor(.orange.opacity(0.8))
                }
            }
            .padding(8)

            // Veri yok overlay
            if entry.entryType == .noData {
                noDataOverlay
            }
        }
    }

    private var noDataOverlay: some View {
        VStack(spacing: 8) {
            Text("🥗")
                .font(.system(size: 32))
            Text("NutriLens'i\naç ve tara")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundColor(.white.opacity(0.7))
        }
    }
}

// MARK: MediumCalorieWidgetView (systemMedium — 4x2)
/// Orta widget: Progress + Makro özeti + En son yemek
struct MediumCalorieWidgetView: View {
    let entry: CalorieEntry

    var body: some View {
        HStack(spacing: 12) {
            // Sol: Dairesel progress
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.1), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: entry.snapshot.progress)
                    .stroke(
                        AngularGradient(
                            colors: [
                                Color(red: 0.13, green: 0.78, blue: 0.50),
                                Color(red: 0.0,  green: 0.50, blue: 0.80),
                            ],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                VStack(spacing: 2) {
                    Text(entry.snapshot.statusEmoji)
                        .font(.title2)
                    Text("\(Int(entry.snapshot.progress * 100))%")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
            }
            .frame(width: 90, height: 90)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Kalori ilerleme halkası, \(Int(entry.snapshot.progress * 100)) yüzde")

            // Sağ: Detaylar
            VStack(alignment: .leading, spacing: 6) {
                // Başlık
                Text("Bugünkü Denge")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.5))
                    .accessibilityHidden(true)

                // Tüketilen
                HStack {
                    Image(systemName: "fork.knife")
                        .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))
                        .font(.caption)
                    Text("\(Int(entry.snapshot.consumedCalories)) kcal yendi")
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundColor(.white)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(Int(entry.snapshot.consumedCalories)) kalori tüketildi")

                // Yakılan (HealthKit varsa)
                if entry.snapshot.activeEnergyBurned > 0 {
                    HStack {
                        Image(systemName: "flame.fill")
                            .foregroundColor(.orange)
                            .font(.caption)
                        Text("\(Int(entry.snapshot.activeEnergyBurned)) kcal yakıldı")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .accessibilityLabel("\(Int(entry.snapshot.activeEnergyBurned)) kalori yakıldı")
                }

                Divider().background(Color.white.opacity(0.1))

                // Kalan
                HStack {
                    Text("\(Int(entry.snapshot.remainingCalories)) kcal kaldı")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(Color(red: 0.13, green: 0.78, blue: 0.50))

                    Spacer()

                    // Streak
                    if entry.snapshot.streakDays > 0 {
                        Label("\(entry.snapshot.streakDays) gün", systemImage: "bolt.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.yellow)
                            .accessibilityLabel("\(entry.snapshot.streakDays) günlük seri")
                    }
                }

                // Son öğün
                if let topFood = entry.snapshot.topFoodToday {
                    Text(topFood)
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.4))
                        .lineLimit(1)
                        .accessibilityLabel("Bugün yenen yemekler: \(topFood)")
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.06, blue: 0.14),
                    Color(red: 0.05, green: 0.12, blue: 0.08),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }
}

// MARK: - ─── WİDGET TANIMI ───

/// Widget'ın ana giriş noktası.
/// Bu struct WidgetKit'e widget'ımızı tanıtır.
struct NutriLensCalorieWidget: Widget {
    /// Widget'ın benzersiz tanımlayıcısı.
    /// AppGroupDataStore'da reloadTimelines için kullanılan string ile AYNI olmalı.
    let kind: String = "NutriLensCalorieWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NutriLensTimelineProvider()) { entry in
            // Family bazında farklı görünüm
            NutriLensWidgetEntryView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Kalori Dengesi")
        .description("Günlük kalori takibini anında görün.")
        .supportedFamilies([.systemSmall, .systemMedium])
        // .systemLarge ileride eklenebilir (grafik içerecek)
    }
}

// MARK: - Adaptör View (Family'e göre doğru view)
struct NutriLensWidgetEntryView: View {
    let entry: CalorieEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .systemSmall:
            SmallCalorieWidgetView(entry: entry)
        case .systemMedium:
            MediumCalorieWidgetView(entry: entry)
        default:
            SmallCalorieWidgetView(entry: entry)
        }
    }
}

// MARK: - Widget Bundle (Birden fazla widget varsa)
@main
struct NutriLensWidgetBundle: WidgetBundle {
    var body: some Widget {
        NutriLensCalorieWidget()
        // İleride: NutriLensMacroWidget(), NutriLensStreakWidget()
    }
}

// MARK: - Preview
#Preview(as: .systemSmall) {
    NutriLensCalorieWidget()
} timeline: {
    CalorieEntry.placeholder
    CalorieEntry(date: Date(), snapshot: .placeholder, entryType: .stale)
}
#endif

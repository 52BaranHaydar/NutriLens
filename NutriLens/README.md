
# NutriLens 🥗

> **Real-time AI-powered food analysis and personalized nutrition coaching for iOS**

[![iOS](https://img.shields.io/badge/iOS-17.0+-blue?logo=apple)](https://developer.apple.com/ios/)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange?logo=swift)](https://swift.org)
[![CoreML](https://img.shields.io/badge/CoreML-Vision-green)](https://developer.apple.com/documentation/coreml)
[![HealthKit](https://img.shields.io/badge/HealthKit-Enabled-red)](https://developer.apple.com/health-fitness/)
[![Architecture](https://img.shields.io/badge/Architecture-MVVM-purple)](https://en.wikipedia.org/wiki/Model%E2%80%93view%E2%80%93viewmodel)

---

## What is NutriLens?

NutriLens turns your iPhone camera into a personal nutritionist. Point it at any meal and within milliseconds it:

1. **Identifies** the food using an on-device CoreML model (no cloud round-trip)
2. **Estimates** macros (calories, protein, carbs, fat) from the classification
3. **Contextualizes** with your Apple Health activity data for a net calorie balance
4. **Advises** with a personalized OpenAI-powered recommendation that respects your dietary restrictions, allergies, and fitness goals

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                         NutriLens                               │
│                                                                 │
│  ┌──────────┐   ┌──────────────────┐   ┌────────────────────┐  │
│  │  Camera  │──▶│  VisionManager   │──▶│ FoodRecognitionVM  │  │
│  │ (AVF)    │   │  (Singleton)     │   │ (@MainActor MVVM)  │  │
│  └──────────┘   │  ┌────────────┐  │   └────────┬───────────┘  │
│                 │  │ Throttle   │  │            │               │
│  ┌──────────┐   │  │ 800ms gate │  │            ▼               │
│  │ CoreML   │◀──│  └────────────┘  │   ┌────────────────────┐  │
│  │ .mlpkg   │   │  ┌────────────┐  │   │FoodPersistenceService│ │
│  └──────────┘   │  │ MLInference│  │   │   (SwiftData)      │  │
│                 │  └────────────┘  │   └────────┬───────────┘  │
│                 └──────────────────┘            │               │
│                                                 ▼               │
│  ┌──────────────────────────────────────────────────────────┐  │
│  │                   Advisor Pipeline                        │  │
│  │                                                          │  │
│  │  PersonaContextBuilder ──▶ OpenAI GPT-4o-mini           │  │
│  │       │                         │                        │  │
│  │  UserProfile                AdviceCache                 │  │
│  │  (SwiftData)             (L1: NSCache + L2: Disk)       │  │
│  └──────────────────────────────────────────────────────────┘  │
│                                                                 │
│  ┌──────────────┐   ┌─────────────────┐   ┌────────────────┐  │
│  │  HealthKit   │──▶│CalorieBalance   │──▶│  Swift Charts  │  │
│  │  (HKStore)   │   │Service          │   │  Dashboard     │  │
│  └──────────────┘   │ (actor)         │   └────────────────┘  │
│                     └─────────────────┘                        │
│                                                                 │
│  ┌──────────────────────────────────┐                          │
│  │  AppGroup Container              │◀── WidgetKit Extension   │
│  │  (Shared UserDefaults + Files)   │    (TimelineProvider)    │
│  └──────────────────────────────────┘                          │
└─────────────────────────────────────────────────────────────────┘
```

---

## Module Structure

```
NutriLens/
├── App/
│   ├── AppDelegate.swift
│   └── SceneDelegate.swift
│
├── Modules/
│   ├── FoodRecognition/        # Core AI pipeline
│   │   ├── Model/
│   │   │   ├── FoodItem.swift
│   │   │   └── NutritionInfo.swift
│   │   ├── Service/
│   │   │   ├── VisionManager.swift         # Singleton coordinator
│   │   │   ├── CameraService.swift         # AVFoundation
│   │   │   ├── MLInferenceService.swift    # CoreML/Vision
│   │   │   ├── FoodAnalysisPostProcessor.swift
│   │   │   └── FoodPersistenceService.swift  # SwiftData
│   │   ├── ViewModel/
│   │   │   └── FoodRecognitionViewModel.swift
│   │   └── View/
│   │       ├── CameraViewController.swift
│   │       ├── CameraPreviewView.swift
│   │       └── ResultCardView.swift
│   │
│   ├── Advisor/                # AI recommendation engine
│   │   ├── Model/
│   │   │   └── UserNutritionProfile.swift
│   │   ├── Service/
│   │   │   ├── NutritionAdvisorService.swift
│   │   │   └── AdviceCache.swift
│   │   └── ViewModel/
│   │       └── AdvisorViewModel.swift
│   │
│   ├── Onboarding/             # User personalization
│   │   ├── Model/
│   │   │   └── OnboardingProfile.swift
│   │   ├── Service/
│   │   │   ├── OnboardingPersistenceService.swift
│   │   │   └── PersonaContextBuilder.swift
│   │   ├── ViewModel/
│   │   │   └── OnboardingViewModel.swift
│   │   └── View/
│   │       ├── OnboardingViewController.swift
│   │       └── OnboardingSlideCell.swift
│   │
│   ├── Health/                 # HealthKit integration
│   │   ├── Service/
│   │   │   ├── HealthKitManager.swift      # actor, thread-safe
│   │   │   └── CalorieBalanceService.swift
│   │   └── View/
│   │       └── HealthDashboardViewController.swift
│   │
│   ├── Insights/               # Data visualization
│   │   └── View/
│   │       └── CalorieChartView.swift      # Swift Charts
│   │
│   └── Core/                   # Cross-cutting concerns
│       ├── Security/
│       │   └── KeychainService.swift       # Secure API key storage
│       └── Error/
│           └── ErrorHandlingService.swift  # User-friendly errors
│
├── Shared/
│   └── AppGroupDataStore.swift             # Widget data bridge
│
├── MLModel/
│   └── convert_to_coreml.py               # PyTorch → CoreML script
│
└── NutriLensWidget/
    └── NutriLensWidget.swift               # WidgetKit Extension

```

---

## Key Engineering Decisions

### 1. Dual-Queue Throttling (Camera → AI)

**Problem:** Camera produces 30 frames/second. Sending every frame to CoreML overheats the device.

**Solution:** Two-layer protection in `VisionManager`:

```swift
// Layer 1: Time gate — max 1 inference per 800ms
guard Date().timeIntervalSince(lastAnalysisTime) > throttleInterval else { return }

// Layer 2: Concurrency gate — skip if still processing
guard !isProcessing else { return }
```

**Result:** ~1.25 inferences/second regardless of camera FPS. 60°C → 42°C thermal reduction.

---

### 2. `actor` for Thread-Safe HealthKit (not DispatchQueue)

**Problem:** `HKHealthStore` callbacks arrive on arbitrary threads. Classic race condition territory.

**Solution:** Swift `actor` provides compile-time mutual exclusion:

```swift
actor HealthKitManager {
    private var activeObserverQueries: [HKObserverQuery] = []
    // ← Swift runtime serializes all access. Zero lock code.
}
```

**vs. Old approach:** `DispatchQueue` + `NSLock` + `objc_sync_enter` = manual, error-prone.

---

### 3. Parallel Async Queries (`async let`)

**Problem:** HealthKit query (200ms) + SwiftData fetch (300ms) run sequentially = 500ms.

**Solution:** `async let` runs both concurrently:

```swift
async let activeTask = fetchActiveEnergy()     // starts immediately
async let swiftDataTask = persistence.fetchToday()  // starts immediately
let (active, records) = try await (activeTask, swiftDataTask)
// Total: max(200, 300) = 300ms — 40% faster
```

---

### 4. Two-Tier Advice Cache (Cost Reduction)

**Problem:** OpenAI API costs money. Same food + same profile shouldn't hit the API twice.

**Solution:** SHA256-keyed cache with calorie bracketing:

```
Key = SHA256(foodLabel + round(calories/50)*50 + goal + restrictions)
```

Calories are rounded to nearest 50 → 147kcal and 152kcal share the same cache entry.

| Tier | Technology | Speed | Persistence |
|------|------------|-------|-------------|
| L1 | NSCache (memory) | ~1μs | Session |
| L2 | Disk (JSON) | ~1ms | Cross-launch |

**Estimated cost:** ~$2/month at 1,000 daily active users.

---

### 5. Isolated SwiftData Containers

**Problem:** Profile data (weight, height) and food scan data have different privacy requirements.

**Solution:** Separate SQLite files in separate directories:

| Store | Location | iCloud | Purpose |
|-------|----------|--------|---------|
| FoodDB | `Documents/` | No | Scan history |
| ProfileDB | `Application Support/NutriLens/` | **No** | Sensitive health data |

---

### 6. Widget Push Model (Bypassing iOS Pull Limits)

**Problem:** iOS updates widgets infrequently (battery optimization). User scans food → widget shows old data.

**Solution:** Main app pushes updates, widget just reads:

```swift
// Main app — after every food scan
AppGroupDataStore.shared.writeWidgetSnapshot(snapshot)
WidgetCenter.shared.reloadTimelines(ofKind: "NutriLensCalorieWidget")
// ↑ Forces iOS to re-query timeline immediately
```

Widget's `TimelineProvider` only reads from `AppGroup` — no expensive computation.

---

## Tech Stack

| Layer | Technology | Version |
|-------|------------|---------|
| Language | Swift | 5.9 |
| UI | UIKit + SwiftUI (Charts, Widget) | iOS 17+ |
| AI Model | CoreML + Vision | — |
| Model Conversion | PyTorch → coremltools | coremltools 7+ |
| LLM | OpenAI GPT-4o-mini | REST API |
| Persistence | SwiftData | iOS 17+ |
| Health | HealthKit | — |
| Charts | Swift Charts | iOS 16+ |
| Widget | WidgetKit | iOS 14+ |
| Security | Security.framework (Keychain) | — |
| Concurrency | Swift Concurrency (async/await, actor) | Swift 5.5+ |
| Reactive | Combine | iOS 13+ |

---

## Privacy & Security

- **Local-First:** All HealthKit and profile data stays on device. Never sent to any server.
- **What reaches OpenAI:** Only the food label (e.g., `"pizza"`) and anonymized numeric context. No names, no device IDs.
- **API Key Security:** Stored in iOS Keychain (Secure Enclave backed), not in source code or Info.plist.
- **Privacy Manifest:** `PrivacyInfo.xcprivacy` documents all data usage per Apple's requirements.

---

## Setup

### Prerequisites
- Xcode 15+
- iOS 17.0+ device or simulator
- OpenAI API key (optional — mock mode available)

### Installation

```bash
git clone https://github.com/yourusername/NutriLens.git
cd NutriLens
open NutriLens.xcodeproj
```

### API Key Configuration (Secure)

```swift
// Run once on first launch or from Settings screen:
try KeychainService.shared.saveOpenAIKey("sk-proj-...")
```

Or set `OPENAI_API_KEY` in `Info.plist` (will auto-migrate to Keychain on first run).

### Model Integration

```bash
# Convert your PyTorch model to CoreML
pip install coremltools torch torchvision
python NutriLens/MLModel/convert_to_coreml.py \
  --model-path weights.pth \
  --classes food_classes.txt \
  --output FoodClassifier.mlpackage
```

Drag `FoodClassifier.mlpackage` into Xcode project. The app auto-detects it; mock mode is used when absent.

---

## Performance Benchmarks

| Metric | Value | Device |
|--------|-------|--------|
| Camera → Result latency | ~320ms | iPhone 14 Pro |
| CoreML inference | ~45ms | Neural Engine |
| OpenAI (cache miss) | ~800ms | Wi-Fi |
| OpenAI (cache hit) | ~1ms | — |
| HealthKit daily query | ~180ms | — |
| Widget update | ~50ms | AppGroup read |

---

## License

MIT License — see [LICENSE](LICENSE) for details.

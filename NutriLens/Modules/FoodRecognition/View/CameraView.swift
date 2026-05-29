//
//  CameraView.swift
//  NutriLens
//
//  Created by Baran on 27.05.2026.
//


import SwiftUI
import AVFoundation
import PhotosUI

struct CameraView: View {
    @StateObject private var viewModel = FoodRecognitionViewModel()
    @State private var animateScan = false
    @State private var selectedItem: PhotosPickerItem? = nil
    
    var body: some View {
        ZStack {
            // 1. Kamera Önizleme (Arka Plan)
            if viewModel.hasCameraPermission {
                CameraPreviewRepresentable(session: viewModel.previewLayer.session)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }
            
            // 2. Karanlık Gradient Overlay (Okunabilirlik için)
            LinearGradient(
                colors: [
                    Color.black.opacity(0.4),
                    Color.clear,
                    Color.clear,
                    Color.black.opacity(0.6)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            
            // 3. Viewfinder Çerçevesi (Merkezde)
            ViewfinderOverlay()
                .frame(width: 280, height: 280)
                .offset(y: -40)
            
            // 4. Tarama Çizgisi Animasyonu
            if viewModel.recognitionState == .analyzing {
                ScanLine()
                    .frame(width: 280, height: 280)
                    .offset(y: -40)
            }
            
            // 5. Üst Bilgi Barı ve Galeri Butonu
            VStack {
                switch viewModel.recognitionState {
                case .result, .lowConfidence:
                    EmptyView()
                default:
                    HStack {
                        Spacer()
                        Text("🥗 NutriLens")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                            .offset(x: 22)
                        Spacer()
                        
                        PhotosPicker(selection: $selectedItem, matching: .images) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.white.opacity(0.15))
                                .clipShape(Circle())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                Spacer()
            }
            
            // 6. Durum Mesajı ve Spinner
            VStack {
                Spacer()
                HStack(spacing: 8) {
                    if viewModel.recognitionState == .analyzing {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(statusMessage)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
                .cornerRadius(20)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
                .offset(y: -240)
            }
            
            // 7. Sonuç Kartı (Bottom Sheet)
            VStack {
                Spacer()
                if case let .result(foodItem) = viewModel.recognitionState {
                    SwiftUIResultCard(foodItem: foodItem, viewModel: viewModel)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if case let .lowConfidence(foodItem) = viewModel.recognitionState {
                    SwiftUIResultCard(foodItem: foodItem, viewModel: viewModel)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.75), value: viewModel.recognitionState)
            
            // 8. İzin Yoksa Gösterilecek Ekran
            if !viewModel.hasCameraPermission {
                switch viewModel.recognitionState {
                case .result, .lowConfidence:
                    EmptyView()
                default:
                    CameraPermissionDeniedView(selectedItem: $selectedItem)
                }
            }
        }
        .onChange(of: selectedItem) { newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    viewModel.analyzePickedImage(image)
                }
            }
        }
        .onAppear {
            viewModel.startCamera()
        }
        .onDisappear {
            viewModel.stopCamera()
        }
    }
    
    private var statusMessage: String {
        switch viewModel.recognitionState {
        case .idle:
            return "Tabağı çerçeve içine al"
        case .analyzing:
            return "Analiz ediliyor..."
        case .result:
            return "Yemek tanındı!"
        case .lowConfidence:
            return "Emin değilim, doğrular mısın?"
        case .error(let msg):
            return msg
        }
    }
}

// MARK: - CameraPreviewRepresentable
struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession?
    
    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        if let session {
            view.bind(to: session)
        }
        return view
    }
    
    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        if let session, uiView.previewLayer.session != session {
            uiView.bind(to: session)
        }
    }
}

// MARK: - ViewfinderOverlay
struct ViewfinderOverlay: View {
    @State private var scale: CGFloat = 0.95
    
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let length: CGFloat = 24
            
            Path { path in
                // Sol Üst
                path.move(to: CGPoint(x: 0, y: length))
                path.addLine(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: length, y: 0))
                
                // Sağ Üst
                path.move(to: CGPoint(x: w - length, y: 0))
                path.addLine(to: CGPoint(x: w, y: 0))
                path.addLine(to: CGPoint(x: w, y: length))
                
                // Sol Alt
                path.move(to: CGPoint(x: 0, y: h - length))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.addLine(to: CGPoint(x: length, y: h))
                
                // Sağ Alt
                path.move(to: CGPoint(x: w - length, y: h))
                path.addLine(to: CGPoint(x: w, y: h))
                path.addLine(to: CGPoint(x: w, y: h - length))
            }
            .stroke(Color(red: 0.2, green: 0.9, blue: 0.6), lineWidth: 3)
            .scaleEffect(scale)
            .onAppear {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                    scale = 1.05
                }
            }
        }
    }
}

// MARK: - ScanLine
struct ScanLine: View {
    @State private var offset: CGFloat = 0
    
    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.clear, Color(red: 0.2, green: 0.9, blue: 0.6).opacity(0.8), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(height: 4)
                .offset(y: offset)
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                        offset = h - 4
                    }
                }
        }
    }
}

// MARK: - CameraPermissionDeniedView
struct CameraPermissionDeniedView: View {
    @Binding var selectedItem: PhotosPickerItem?
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.95).ignoresSafeArea()
            
            VStack(spacing: 20) {
                Text("📷")
                    .font(.system(size: 64))
                Text("Kamera Bulunamadı veya İzin Yok")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                Text("Gıda analizi yapabilmek için kamera izni gerekiyor.\nEğer cihazınızda kamera yoksa galeriden fotoğraf seçebilirsiniz.")
                    .font(.system(size: 14))
                    .foregroundColor(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
                
                VStack(spacing: 12) {
                    PhotosPicker(selection: $selectedItem, matching: .images) {
                        HStack {
                            Image(systemName: "photo.on.rectangle.angled")
                            Text("Galeriden Fotoğraf Seç")
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color(red: 0.13, green: 0.78, blue: 0.50))
                        .cornerRadius(12)
                    }
                    
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("Ayarları Aç")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(12)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
            }
            .padding(30)
        }
    }
}

// MARK: - SwiftUIResultCard
struct SwiftUIResultCard: View {
    let foodItem: FoodItem
    let viewModel: FoodRecognitionViewModel
    
    var body: some View {
        VStack(spacing: 16) {
            // Drag Indicator
            RoundedRectangle(cornerRadius: 2.5)
                .fill(Color.white.opacity(0.4))
                .frame(width: 36, height: 4)
                .padding(.top, 12)
            
            // Food Icon
            Text(emojiForFood(foodItem.rawLabel))
                .font(.system(size: 48))
            
            // Food Name
            Text(foodItem.displayName)
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
            
            // Match Confidence
            Text("🎯 \(foodItem.confidencePercentage) Eşleşme")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(red: 0.2, green: 0.9, blue: 0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color(red: 0.2, green: 0.8, blue: 0.5).opacity(0.2))
                .cornerRadius(10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(red: 0.2, green: 0.8, blue: 0.5).opacity(0.6), lineWidth: 1)
                )
            
            // Macros Pillars
            HStack(spacing: 12) {
                MacroPillar(emoji: "🔥", value: "\(Int(foodItem.nutrition.calories))", unit: "kkal", color: Color(red: 1, green: 0.5, blue: 0.2))
                MacroPillar(emoji: "💪", value: String(format: "%.1f", foodItem.nutrition.protein), unit: "g prot", color: Color(red: 0.4, green: 0.6, blue: 1))
                MacroPillar(emoji: "🌾", value: String(format: "%.1f", foodItem.nutrition.carbohydrates), unit: "g karb", color: Color(red: 1, green: 0.8, blue: 0.2))
                MacroPillar(emoji: "🥑", value: String(format: "%.1f", foodItem.nutrition.fat), unit: "g yağ", color: Color(red: 0.6, green: 0.9, blue: 0.4))
            }
            .padding(.horizontal, 20)
            
            // Confirm Button
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                viewModel.confirmDetection(foodItem)
            } label: {
                Text("✓  Doğrula ve Kaydet")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color(red: 0.2, green: 0.78, blue: 0.5))
                    .cornerRadius(12)
            }
            .padding(.horizontal, 20)
            
            // Retry Button
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.retryAnalysis()
            } label: {
                Text("Emin değil misin? Tekrar tara")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.6))
            }
            .padding(.bottom, 20)
        }
        .background(.ultraThinMaterial)
        .cornerRadius(24)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
    
    private func emojiForFood(_ label: String) -> String {
        let emojiMap: [String: String] = [
            "pizza": "🍕", "salad": "🥗", "burger": "🍔",
            "sushi": "🍣", "pasta": "🍝", "chicken_rice": "🍚",
            "baklava": "🍯", "kebab": "🥙",
        ]
        return emojiMap[label] ?? "🍽️"
    }
}

// MARK: - MacroPillar
struct MacroPillar: View {
    let emoji: String
    let value: String
    let unit: String
    let color: Color
    
    var body: some View {
        VStack(spacing: 4) {
            Text(emoji)
                .font(.system(size: 16))
            Text(value)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
            Text(unit)
                .font(.system(size: 9))
                .foregroundColor(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(color.opacity(0.12))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(color.opacity(0.3), lineWidth: 1)
        )
    }
}

struct CameraView_Previews: PreviewProvider {
    static var previews: some View {
        CameraView()
    }
}

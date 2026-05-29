
//
//  CameraPreviewView.swift
//  NutriLens — Kamera Önizleme Görünümü
//

//  AÇIKLAMA:
//  UIView alt sınıfı. Tek sorumluluğu: AVCaptureVideoPreviewLayer'ı
//  ekranda göstermek ve layout değişikliklerinde boyutunu güncellemek.
//
//  NEDEN AYRI BİR UIView?
//  ViewController'a direkt layer eklemek yerine bu wrapper'ı kullanmak:
//    - Preview davranışını encapsulate eder (kapsüller)
//    - Storyboard/XIB ile kolayca bağlanır (@IBOutlet)
//    - İleride scan animasyonu, viewfinder overlay eklemek kolaylaşır
//    - Reusable — başka ekranlarda da kullanılabilir
//

import UIKit
import AVFoundation

final class CameraPreviewView: UIView {

    // MARK: - Initialization
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
    }
    
    private func setupView() {
        backgroundColor = .black
    }

    // MARK: - Layer Override

    /// UIView'un layer sınıfını AVCaptureVideoPreviewLayer olarak ayarlıyoruz.
    /// Bu teknik: UIView'un kendi layer'ını kamera preview'una dönüştürür.
    /// Ekstra layer eklemeye gerek kalmaz, performans maksimuma çıkar.
    override class var layerClass: AnyClass {
        return AVCaptureVideoPreviewLayer.self
    }

    /// Tip-güvenli (type-safe) preview layer erişimi.
    /// `layer` property'si UIView'dan geliyor ama biz AVCaptureVideoPreviewLayer
    /// olarak döküyoruz — `layerClass` override sayesinde bu güvenli.
    var previewLayer: AVCaptureVideoPreviewLayer {
        return layer as! AVCaptureVideoPreviewLayer
    }

    // MARK: - Session Bağlantısı

    /// Bu view'u bir AVCaptureSession ile bağlar.
    /// ViewController, ViewModel'den aldığı session'ı buraya geçirir.
    func bind(to session: AVCaptureSession) {
        previewLayer.session = session
        previewLayer.videoGravity = .resizeAspectFill
    }

    // MARK: - Layout

    /// Frame değiştiğinde (rotasyon, split screen) preview layer da güncellenir.
    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}


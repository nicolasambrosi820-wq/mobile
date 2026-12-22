import SwiftUI
import VisionKit

struct DocumentScanner: UIViewControllerRepresentable {
    static var available: Bool { VNDocumentCameraViewController.isSupported }
    let done: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let v = VNDocumentCameraViewController()
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([UIImage]) -> Void
        init(_ d: @escaping ([UIImage]) -> Void) { done = d }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<scan.pageCount).map(scan.imageOfPage(at:)))
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { done([]) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { done([]) }
    }
}

struct CodeScanner: View {
    static var available: Bool { DataScannerViewController.isSupported }
    let done: (Code?) -> Void
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if DataScannerViewController.isAvailable { Live(done: done).ignoresSafeArea() }
            else {
                Text("Consenti l'uso della fotocamera in Impostazioni › Tasca.")
                    .foregroundStyle(.white).multilineTextAlignment(.center).padding(40)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { done(nil) } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 48, height: 48).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .padding(.trailing, 16)
            .accessibilityLabel("Chiudi")
        }
        .overlay(alignment: .bottom) {
            Text("Inquadra il codice della tessera").font(.headline).foregroundStyle(.white)
                .padding(.horizontal, 24).frame(height: 52).glassEffect(.regular, in: .capsule).padding(.bottom, 12)
        }
    }

    private struct Live: UIViewControllerRepresentable {
        let done: (Code?) -> Void
        func makeCoordinator() -> Coordinator { Coordinator(done) }
        func makeUIViewController(context: Context) -> DataScannerViewController {
            let v = DataScannerViewController(recognizedDataTypes: [.barcode()], qualityLevel: .balanced, isHighlightingEnabled: true)
            v.delegate = context.coordinator
            return v
        }
        func updateUIViewController(_ v: DataScannerViewController, context: Context) { if !v.isScanning { try? v.startScanning() } }
        static func dismantleUIViewController(_ v: DataScannerViewController, coordinator: Coordinator) { v.stopScanning() }

        @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
            let done: (Code?) -> Void
            var fired = false
            init(_ d: @escaping (Code?) -> Void) { done = d }
            func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
                guard !fired else { return }
                for case .barcode(let b) in items {
                    guard let v = b.payloadStringValue, !v.isEmpty else { continue }
                    fired = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    done(Code(value: v, symbology: Symbology(b.observation.symbology), gs1: b.observation.isGS1DataCarrier ? true : nil))
                    return
                }
            }
        }
    }
}

/// Ritaglio a mano: quattro angoli da trascinare.
struct CropView: View {
    let image: UIImage
    let done: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var quad: Quad = Imaging.fullQuad.map { CGPoint(x: 0.04 + $0.x * 0.92, y: 0.04 + $0.y * 0.92) }
    @State private var start: CGPoint?

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                let k = min(g.size.width / image.size.width, g.size.height / image.size.height)
                let s = CGSize(width: image.size.width * k, height: image.size.height * k)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: image).resizable()
                    outline(s).fill(.white.opacity(0.12))
                    outline(s).stroke(.white, lineWidth: 2)
                    ForEach(0..<4, id: \.self) { i in
                        Circle().fill(.white.opacity(0.001)).frame(width: 56, height: 56)
                            .overlay { Circle().stroke(.white, lineWidth: 3).frame(width: 26, height: 26) }
                            .contentShape(.circle)
                            .position(x: quad[i].x * s.width, y: quad[i].y * s.height)
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .onChanged { v in
                                    let o = start ?? quad[i]
                                    if start == nil { start = o }
                                    quad[i] = CGPoint(x: min(1, max(0, o.x + v.translation.width / s.width)),
                                                      y: min(1, max(0, o.y + v.translation.height / s.height)))
                                }
                                .onEnded { _ in start = nil })
                    }
                }
                .frame(width: s.width, height: s.height)
                .position(x: g.size.width / 2, y: g.size.height / 2)
            }
            .padding(28)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Ritaglia").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Fatto", systemImage: "checkmark") { done(Imaging.crop(image, quad)); dismiss() } }
            }
        }
        .environment(\.colorScheme, .dark)
        .task { if let q = await Imaging.findDocument(image) { withAnimation(.smooth) { quad = q } } }
    }

    private func outline(_ s: CGSize) -> Path {
        Path { p in
            p.addLines(quad.map { CGPoint(x: $0.x * s.width, y: $0.y * s.height) })
            p.closeSubpath()
        }
    }
}

import UIKit
import AVFoundation
import AudioToolbox
import PhotosUI
import Vision
import Flutter

final class MediaInput: NSObject, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private var callback: FlutterResult?
    private var action = ""
    private var folder: URL?
    var busy: Bool { callback != nil }

    private func finish(_ value: Any?) {
        let reply = callback
        callback = nil
        action = ""
        folder = nil
        reply?(value)
    }

    func open(_ method: String, beep: Bool, images: URL, from presenter: UIViewController, reply: @escaping FlutterResult) {
        guard !busy, presenter.presentedViewController == nil else {
            reply(FlutterError(code:"busy",message:"请先完成上一次操作",details:nil)); return
        }
        callback = reply
        action = method
        folder = images
        if method == "pick" || method == "readCode" {
            var options = PHPickerConfiguration()
            options.filter = .images
            options.selectionLimit = 1
            let picker = PHPickerViewController(configuration: options)
            picker.delegate = self
            picker.modalPresentationStyle = .fullScreen
            presenter.present(picker, animated: true)
            return
        }
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            finish(FlutterError(code:"camera",message:"相机不可用",details:nil)); return
        }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                guard granted, presenter.viewIfLoaded?.window != nil else {
                    self.finish(FlutterError(code:"camera",message:"请在系统设置中允许使用相机",details:nil)); return
                }
                if method == "scan" {
                    let scanner = Scanner()
                    scanner.beep = beep
                    scanner.done = { [weak self] value in self?.finish(value) }
                    scanner.modalPresentationStyle = .fullScreen
                    presenter.present(scanner, animated: true)
                } else {
                    let picker = UIImagePickerController()
                    picker.sourceType = .camera
                    picker.delegate = self
                    picker.modalPresentationStyle = .fullScreen
                    presenter.present(picker, animated: true)
                }
            }
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated:true) { self.finish(nil) }
    }
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey:Any]) {
        let image = info[.originalImage] as? UIImage
        picker.dismiss(animated:true) { self.process(image) }
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated:true) {
            guard let source = results.first?.itemProvider else { self.finish(nil); return }
            source.loadObject(ofClass: UIImage.self) { object, _ in
                DispatchQueue.main.async { self.process(object as? UIImage) }
            }
        }
    }
    private func process(_ input: UIImage?) {
        guard let original = input, let folder = folder else {
            finish(FlutterError(code:"image", message:"读取失败", details:nil)); return
        }
        let reading = action == "readCode"
        DispatchQueue.global(qos: .userInitiated).async {
            let bound: CGFloat = reading ? 3000 : 1600
            let ratio = min(CGFloat(1), bound / max(original.size.width, original.size.height))
            let size = CGSize(width: original.size.width*ratio, height: original.size.height*ratio)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let image = UIGraphicsImageRenderer(size:size,format:format).image { _ in
                UIColor.white.setFill()
                UIRectFill(CGRect(origin:.zero,size:size))
                original.draw(in:CGRect(origin:.zero,size:size))
            }
            do {
                let value: String
                if reading {
                    guard let cg = image.cgImage else { throw LocalError.invalid }
                    let request = VNDetectBarcodesRequest()
                    try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
                    guard let code = request.results?.compactMap({ $0.payloadStringValue }).first, !code.isEmpty
                    else { throw LocalError.invalid }
                    value = code
                } else {
                    let url = folder.appendingPathComponent("product-\(UUID().uuidString).jpg")
                    guard let data = image.jpegData(compressionQuality:0.84) else { throw LocalError.invalid }
                    try data.write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
                    value = url.path
                }
                DispatchQueue.main.async { self.finish(value) }
            } catch {
                DispatchQueue.main.async {
                    self.finish(FlutterError(code:"image",message:reading ? "没有识别到条码" : "读取失败",details:nil))
                }
            }
        }
    }
}

private final class Scanner: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var done: ((Any?) -> Void)?
    var beep = false
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "expiry.capture")
    private lazy var preview = AVCaptureVideoPreviewLayer(session: session)
    private var submitted = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        let back = UIButton(type: .close)
        back.translatesAutoresizingMaskIntoConstraints = false
        back.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        view.addSubview(back)
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.leadingAnchor,constant:16),
            back.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor,constant:12),
            back.widthAnchor.constraint(equalToConstant:44),back.heightAnchor.constraint(equalToConstant:44)
        ])
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        if let orientation = view.window?.windowScene?.interfaceOrientation,
           let direction = AVCaptureVideoOrientation(rawValue: orientation.rawValue),
           preview.connection?.isVideoOrientationSupported == true { preview.connection?.videoOrientation = direction }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let session = self.session
        queue.async {
            do {
                guard let lens = AVCaptureDevice.default(for:.video) else { throw LocalError.unavailable }
                let input = try AVCaptureDeviceInput(device:lens)
                guard session.canAddInput(input) else { throw LocalError.unavailable }
                session.addInput(input)
                let output = AVCaptureMetadataOutput()
                guard session.canAddOutput(output) else { throw LocalError.unavailable }
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self,queue:.main)
                let types: [AVMetadataObject.ObjectType] = [.ean13,.ean8,.upce,.code128,.code39,.code93,.qr,.dataMatrix,.itf14,.pdf417,.aztec]
                let supported = types.filter { output.availableMetadataObjectTypes.contains($0) }
                guard !supported.isEmpty else { throw LocalError.unavailable }
                output.metadataObjectTypes = supported
                session.startRunning()
            } catch {
                DispatchQueue.main.async { self.complete(FlutterError(code:"scan",message:"相机不可用",details:nil)) }
            }
        }
    }
    @objc private func cancel() { complete(nil) }
    private func complete(_ value: Any?) {
        guard !submitted else { return }
        submitted = true
        let session = self.session
        queue.async { session.stopRunning() }
        let callback = done
        done = nil
        dismiss(animated:true) { callback?(value) }
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !submitted, let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, !code.isEmpty else { return }
        if beep { AudioServicesPlaySystemSound(1108) }
        complete(code)
    }
}

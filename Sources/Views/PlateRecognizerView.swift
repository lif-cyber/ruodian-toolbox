import SwiftUI
import PhotosUI
import UIKit

// MARK: - 车牌记录（本机保存最近 50 条）

final class PlateStore: ObservableObject {
    static let shared = PlateStore()
    @Published private(set) var records: [PlateRecord] = []
    private let key = "ruodian.plate.records.v1"
    private let maxCount = 50

    private init() { load() }

    func add(plate: String, kind: String, source: String) {
        // 同一车牌同一天重复识别时，只保留最新一条
        records.removeAll { $0.plate == plate && Calendar.current.isDateInToday($0.date) }
        records.insert(PlateRecord(plate: plate, kind: kind, date: Date(), source: source), at: 0)
        if records.count > maxCount { records = Array(records.prefix(maxCount)) }
        save()
    }

    func delete(_ record: PlateRecord) {
        records.removeAll { $0.id == record.id }
        save()
    }

    func clear() {
        records = []
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([PlateRecord].self, from: data) else { return }
        records = list
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - 车牌识别页面

struct PlateRecognizerView: View {
    @StateObject private var store = PlateStore.shared
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var selectedImage: UIImage? = nil
    @State private var showCamera = false
    @State private var isRecognizing = false
    @State private var results: [PlateCandidate] = []
    @State private var message: String? = nil
    @State private var manualText = ""
    @State private var copiedPlate: String? = nil
    @State private var showClearConfirm = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                introCard
                if isRecognizing { recognizingCard }
                if let msg = message { ErrorNote(text: msg) }
                if !results.isEmpty { resultsCard }
                if let img = selectedImage { imagePreviewCard(img) }
                manualCard
                if !store.records.isEmpty { historyCard }
                tipsCard
            }
            .padding(16)
        }
        .background(AppTheme.pageBG)
        .navigationTitle("车牌识别")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showCamera) {
            CameraImagePicker(onPicked: { img in
                showCamera = false
                recognize(image: img, source: "拍照")
            }, onCancel: {
                showCamera = false
            })
            .ignoresSafeArea()
        }
        .onChange(of: photoItem) { item in
            guard let item else { return }
            Task { @MainActor in
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    recognize(image: img, source: "相册")
                } else {
                    message = "读取照片失败，请重新选择一张图片。"
                }
            }
        }
        .onAppear {
            // 仅自动化测试用：-platefixture 图片名 时自动识别内置测试图
            guard selectedImage == nil, let fixture = debugLaunchArg("-platefixture"),
                  let img = UIImage(named: fixture) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if selectedImage == nil { recognize(image: img, source: "测试图") }
            }
        }
        .confirmationDialog("清空全部车牌记录？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空", role: .destructive) { store.clear() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后无法恢复")
        }
    }

    // MARK: 卡片

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.orange.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: "car.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(AppTheme.orange)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("拍照 / 选图识别车牌")
                        .font(.headline)
                    Text("本机离线识别，不联网、不上传照片")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        showCamera = true
                    } label: {
                        Label("拍照识别", systemImage: "camera.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                    Label("从相册选图", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            Text("支持蓝牌 / 黄牌（7 位）、新能源绿牌 / 黄绿双拼（8 位）、警 / 学 / 挂 / 港 / 澳 / 领等特殊车牌。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var recognizingCard: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在本机识别车牌…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var resultsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(results.count > 1 ? "识别到 \(results.count) 个车牌" : "识别结果")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(results, id: \.plate) { c in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(c.display)
                            .font(.system(size: 30, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .textSelection(.enabled)
                        Spacer(minLength: 4)
                        Text("匹配度 \(c.confidenceLabel)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(AppTheme.accent.opacity(0.14), in: Capsule())
                            .foregroundStyle(AppTheme.accent)
                    }
                    HStack(spacing: 6) {
                        pill(c.kind.label, color: kindColor(c.kind))
                        pill(c.province, color: AppTheme.accent)
                    }
                    Button {
                        UIPasteboard.general.string = c.plate
                        copiedPlate = c.plate
                    } label: {
                        Label(copiedPlate == c.plate ? "已复制" : "复制车牌", systemImage: copiedPlate == c.plate ? "checkmark" : "doc.on.doc")
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(12)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .card()
    }

    private func imagePreviewCard(_ img: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("已选照片")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("清除") {
                    selectedImage = nil
                    results = []
                    message = nil
                    copiedPlate = nil
                    photoItem = nil
                }
                .font(.footnote)
            }
            Image(uiImage: img)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text("照片只在本机内存中处理，不会上传或保存。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var manualCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            InputField(title: "手动输入 / 校验车牌", placeholder: "例如 京A12345、粤BD12345、苏E1234警", text: $manualText, keyboard: .default)
            ActionButton(title: "校验车牌", icon: "checkmark.seal.fill") {
                let found = PlateParser.parseManual(manualText)
                if found.isEmpty {
                    results = []
                    message = "没有识别到合法车牌格式。普通车牌为「省份简称 + 字母 + 5 位」，新能源车牌为 8 位（如 粤BD12345、粤B12345D），特殊车牌末尾可带 警 / 学 / 挂 / 港 / 澳 / 领。"
                } else {
                    message = nil
                    results = found
                    copiedPlate = nil
                    for c in found.prefix(3) { store.add(plate: c.plate, kind: c.kind.label, source: "手动") }
                }
            }
            Text("照片识别不准时，可以在这里手动输入校正，也可以当车牌格式校验器用。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("车牌记录（\(store.records.count)）")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("清空", role: .destructive) { showClearConfirm = true }
                    .font(.footnote)
            }
            ForEach(store.records) { r in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PlateParser.formatDisplay(r.plate))
                            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        Text("\(r.kind) · \(r.source) · \(Self.dateFormatter.string(from: r.date))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 4)
                    Button {
                        UIPasteboard.general.string = r.plate
                        copiedPlate = r.plate
                    } label: {
                        Image(systemName: copiedPlate == r.plate ? "checkmark" : "doc.on.doc")
                            .font(.footnote)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    Button {
                        store.delete(r)
                    } label: {
                        Image(systemName: "trash")
                            .font(.footnote)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)
                if r.id != store.records.last?.id { Divider() }
            }
        }
        .card()
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("识别小技巧 / 适用场景")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("• 拍照时让车牌占画面大一些、正对车牌、光线均匀，避免反光、泥污和大角度斜拍；一次识别多个车牌时会列出多个结果。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 常见场景：停车场 / 道闸车牌核对、车辆进出登记、访客车辆临时记录、二手车 / 维修厂车辆登记；识别结果仅供参考，以实际车牌为准。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("• 所有识别都由 iPhone 本机 Vision 完成，不联网、不上传照片；车牌记录只保存在本机，最多保存最近 50 条，可随时删除或清空。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    // MARK: 辅助

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
            .lineLimit(1)
    }

    private func kindColor(_ kind: PlateKind) -> Color {
        switch kind {
        case .newEnergySmall: return .green
        case .newEnergyLarge: return AppTheme.orange
        case .special: return AppTheme.purple
        case .standard: return AppTheme.accent
        }
    }

    private func recognize(image: UIImage, source: String) {
        selectedImage = image
        isRecognizing = true
        results = []
        message = nil
        copiedPlate = nil
        PlateOCR.recognize(in: image) { found in
            isRecognizing = false
            results = found
            if found.isEmpty {
                message = "没有识别到车牌。试试让车牌在画面里更大、更清晰、避免反光，或在下方手动输入车牌校验。"
            } else {
                for c in found.prefix(3) {
                    store.add(plate: c.plate, kind: c.kind.label, source: source)
                }
            }
        }
    }
}

// MARK: - 系统相机拍照

struct CameraImagePicker: UIViewControllerRepresentable {
    let onPicked: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        private let parent: CameraImagePicker

        init(_ parent: CameraImagePicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.onPicked(img)
            } else {
                parent.onCancel()
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
            picker.dismiss(animated: true)
        }
    }
}
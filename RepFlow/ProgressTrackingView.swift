import SwiftUI
import SwiftData
import PhotosUI
import Charts
import UIKit

enum ProgressPhotoStorage {
    static func directory() throws -> URL {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw VideoStorageError.supportDirectoryUnavailable
        }
        let folder = support.appendingPathComponent("RepFlow/ProgressPhotos", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues(); values.isExcludedFromBackup = false
        var mutable = folder; try? mutable.setResourceValues(values)
        return folder
    }

    static func save(_ image: UIImage) throws -> String {
        guard let data = image.jpegData(compressionQuality: 0.88) else { throw VideoStorageError.copyFailed }
        let filename = "\(UUID().uuidString).jpg"
        try data.write(to: directory().appendingPathComponent(filename), options: .atomic)
        return filename
    }

    static func image(for filename: String?) -> UIImage? {
        guard let filename, let folder = try? directory() else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(filename).path)
    }

    static func delete(_ filename: String?) {
        guard let filename, let folder = try? directory() else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(filename))
    }

    static func backupFiles() throws -> [(String, Data)] {
        let folder = try directory()
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .map { ($0.lastPathComponent, try Data(contentsOf: $0)) }
    }

    static func importBackupFile(filename: String, data: Data) throws {
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        guard safeName == filename, !safeName.isEmpty else { throw VideoStorageError.copyFailed }
        try data.write(to: directory().appendingPathComponent(safeName), options: .atomic)
    }
}

struct ProgressTrackingView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DailyProgressEntry.day, order: .reverse) private var entries: [DailyProgressEntry]
    @Query private var profiles: [ProgressProfile]
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)
    @State private var weightText = ""
    @State private var pendingPhotos: [ProgressPhotoKind: UIImage] = [:]
    @State private var selectedPhotoKind: ProgressPhotoKind?
    @State private var photoSelection: PhotosPickerItem?
    @State private var showingPhotoPicker = false
    @State private var cameraKind: ProgressPhotoKind?
    @State private var showingProfileEditor = false
    @State private var notice: String?
    private var profile: ProgressProfile? { profiles.first }
    private var selectedEntry: DailyProgressEntry? { entries.first { Calendar.current.isDate($0.day, inSameDayAs: selectedDay) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(eyebrow: "Your measurements, your pace", title: "Progress")
                    profileCard
                    dailyEntryCard
                    bmiCard
                    NavigationLink { ProgressResultsView() } label: {
                        Label("View results and timelapses", systemImage: "chart.xyaxis.line")
                            .font(.headline).frame(maxWidth: .infinity).padding(16)
                            .background(RepFlowStyle.accent, in: RoundedRectangle(cornerRadius: 16)).foregroundStyle(.black)
                    }
                }.padding(20)
            }
            .background(Color.black)
            .navigationTitle("Progress")
            .photosPicker(isPresented: $showingPhotoPicker, selection: $photoSelection, matching: .images)
            .onChange(of: photoSelection) { _, item in if let item { Task { await loadPhoto(item) } } }
            .onChange(of: selectedDay) { _, _ in loadSelectedDay() }
            .onAppear(perform: loadSelectedDay)
            .sheet(item: $cameraKind) { kind in
                ProgressCameraPicker(kind: kind, onCapture: { image in
                    pendingPhotos[kind] = image
                    cameraKind = nil
                }, onCancel: { cameraKind = nil })
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showingProfileEditor) {
                ProgressProfileEditor(profile: profile) { height, target, sex in saveProfile(height: height, target: target, sex: sex) }
            }
            .alert("Progress", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK", role: .cancel) { notice = nil }
            } message: { Text(notice ?? "") }
        }
    }

    private var profileCard: some View {
        ContentCard {
            HStack { Label("Goal and BMI setup", systemImage: "target").font(.headline); Spacer(); Button(profile == nil ? "Set up" : "Edit") { showingProfileEditor = true }.buttonStyle(.bordered).tint(.mint) }
            if let profile {
                Text("\(profile.heightCm, specifier: "%.0f") cm · goal \(profile.targetWeightKg, specifier: "%.1f") kg · \(profile.sex.rawValue)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("South Asian adult BMI thresholds are used for both men and women.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Add your height and goal weight to see your BMI range and an estimated goal date.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var dailyEntryCard: some View {
        ContentCard {
            Label("Daily check-in", systemImage: "calendar.badge.clock").font(.headline)
            DatePicker("Day", selection: $selectedDay, in: ...Date.now, displayedComponents: .date)
            HStack {
                TextField("Weight", text: $weightText).keyboardType(.decimalPad)
                Text("kg").foregroundStyle(.secondary)
            }.textFieldStyle(.roundedBorder)
            Text("Save once a day; you can also pick a previous date to fill in an entry.")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(ProgressPhotoKind.allCases) { kind in
                    ProgressPhotoTile(kind: kind, image: pendingPhotos[kind] ?? ProgressPhotoStorage.image(for: selectedEntry?.photoFilename(for: kind)),
                                      onCamera: { cameraKind = kind }, onPhotos: { selectedPhotoKind = kind; photoSelection = nil; showingPhotoPicker = true })
                }
            }
            Button(action: saveDailyEntry) {
                Label("Save this day", systemImage: "checkmark.circle.fill")
                    .font(.headline).frame(maxWidth: .infinity).padding(14)
                    .background(RepFlowStyle.accent, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.black)
            }
            .disabled(!canSave)
        }
    }

    private var canSave: Bool {
        let validWeight = weightText.trimmingCharacters(in: .whitespaces).isEmpty || parsedWeight != nil
        return validWeight && (parsedWeight != nil || !pendingPhotos.isEmpty || selectedEntry != nil)
    }

    private var parsedWeight: Double? {
        Double(weightText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    @ViewBuilder private var bmiCard: some View {
        if let profile, let weight = selectedEntry?.weightKg ?? entries.first(where: { $0.weightKg != nil })?.weightKg {
            let heightM = profile.heightCm / 100
            let bmi = weight / (heightM * heightM)
            ContentCard {
                Label("BMI context", systemImage: "heart.text.square").font(.headline)
                HStack(alignment: .firstTextBaseline) { Text(String(format: "%.1f", bmi)).font(.system(size: 34, weight: .bold, design: .rounded)); Text(bmiLabel(bmi)).foregroundStyle(.mint) }
                Text("South Asian adult guide: healthy 18.5–22.9; increased risk 23–27.4; high risk starts at 27.5. BMI is a screening measure, not a diagnosis.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @MainActor private func loadPhoto(_ item: PhotosPickerItem) async {
        guard let kind = selectedPhotoKind else { return }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw VideoStorageError.copyFailed }
            pendingPhotos[kind] = image
        } catch { notice = error.localizedDescription }
    }

    private func loadSelectedDay() {
        weightText = selectedEntry?.weightKg.map { String(format: "%.1f", $0) } ?? ""
        pendingPhotos = [:]
    }

    private func saveDailyEntry() {
        guard canSave else { return }
        let day = Calendar.current.startOfDay(for: selectedDay)
        let entry = entries.first { Calendar.current.isDate($0.day, inSameDayAs: day) } ?? DailyProgressEntry(day: day)
        if entry.modelContext == nil { context.insert(entry) }
        if let weight = parsedWeight { entry.weightKg = weight }
        do {
            var replacedPhotos: [String] = []
            for (kind, image) in pendingPhotos {
                let oldFilename = entry.photoFilename(for: kind)
                let newFilename = try ProgressPhotoStorage.save(image)
                entry.setPhotoFilename(newFilename, for: kind)
                if let oldFilename { replacedPhotos.append(oldFilename) }
            }
            try context.save()
            for filename in replacedPhotos { ProgressPhotoStorage.delete(filename) }
            pendingPhotos = [:]
            notice = "Progress saved for \(day.formatted(date: .abbreviated, time: .omitted))."
        } catch { notice = "Could not save this day: \(error.localizedDescription)" }
    }

    private func saveProfile(height: Double, target: Double, sex: ProgressSex) {
        let value = profile ?? ProgressProfile(heightCm: height, targetWeightKg: target, sex: sex)
        if value.modelContext == nil { context.insert(value) }
        value.heightCm = height; value.targetWeightKg = target; value.sex = sex
        try? context.save(); showingProfileEditor = false
    }
}

private struct ProgressPhotoTile: View {
    let kind: ProgressPhotoKind
    let image: UIImage?
    let onCamera: () -> Void
    let onPhotos: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack { Label(kind.rawValue, systemImage: kind.symbol).font(.subheadline.bold()); Spacer(); if image != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint) } }
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { ZStack { RepFlowStyle.panel; Image(systemName: kind.symbol).font(.system(size: 40)).foregroundStyle(.white.opacity(0.35)) } }
            }.frame(maxWidth: .infinity).frame(height: 138).clipShape(RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 8) {
                Button(action: onCamera) { Label("Camera", systemImage: "camera") }.buttonStyle(.borderless).font(.caption)
                    .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                Button(action: onPhotos) { Label("Photos", systemImage: "photo") }.buttonStyle(.borderless).font(.caption)
            }
        }.padding(12).background(RepFlowStyle.panel, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct ProgressProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    let onSave: (Double, Double, ProgressSex) -> Void
    @State private var heightText: String
    @State private var targetText: String
    @State private var sex: ProgressSex

    init(profile: ProgressProfile?, onSave: @escaping (Double, Double, ProgressSex) -> Void) {
        self.onSave = onSave
        _heightText = State(initialValue: profile.map { String(format: "%.0f", $0.heightCm) } ?? "")
        _targetText = State(initialValue: profile.map { String(format: "%.1f", $0.targetWeightKg) } ?? "")
        _sex = State(initialValue: profile?.sex ?? .woman)
    }

    private var height: Double? { Double(heightText.replacingOccurrences(of: ",", with: ".")) }
    private var target: Double? { Double(targetText.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Your goal") {
                    Picker("Profile", selection: $sex) { ForEach(ProgressSex.allCases) { Text($0.rawValue).tag($0) } }
                    HStack { TextField("Height", text: $heightText).keyboardType(.decimalPad); Text("cm").foregroundStyle(.secondary) }
                    HStack { TextField("Goal weight", text: $targetText).keyboardType(.decimalPad); Text("kg").foregroundStyle(.secondary) }
                }
                Section {
                    Text("For adults of South Asian background, the guide uses the same BMI thresholds for men and women: healthy 18.5–22.9, increased risk 23–27.4, and high risk from 27.5. BMI is only one screening measure.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Goal settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if let height, let target { onSave(height, target, sex) } }
                        .disabled(!(height.map { (100...250).contains($0) } ?? false) || !(target.map { (25...400).contains($0) } ?? false))
                }
            }
        }
    }
}

struct ProgressResultsView: View {
    @Query(sort: \DailyProgressEntry.day) private var entries: [DailyProgressEntry]
    @Query private var profiles: [ProgressProfile]
    @Query(sort: \WorkoutSession.startedAt) private var sessions: [WorkoutSession]
    private var profile: ProgressProfile? { profiles.first }
    private var firstDay: Date? {
        sessions.first.map { Calendar.current.startOfDay(for: $0.startedAt) } ?? entries.first.map(\.day)
    }
    private var resultEntries: [DailyProgressEntry] {
        guard let firstDay else { return entries.filter { $0.day <= .now } }
        return entries.filter { $0.day >= firstDay && $0.day <= .now }
    }
    private var weights: [DailyProgressEntry] { resultEntries.filter { $0.weightKg != nil } }
    private var latestWeight: DailyProgressEntry? { weights.last }
    private var latestBMI: Double? {
        guard let profile, let weight = latestWeight?.weightKg else { return nil }
        let heightM = profile.heightCm / 100
        return weight / (heightM * heightM)
    }
    private var estimatedGoalDate: Date? { forecastDate }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let firstDay {
                    Text("Results from \(firstDay.formatted(date: .abbreviated, time: .omitted)) through today")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ContentUnavailableView("No progress entries yet", systemImage: "chart.xyaxis.line", description: Text("Save a daily weight or progress photo to begin your results timeline."))
                }
                weightResults
                ForEach(ProgressPhotoKind.allCases) { kind in
                    ProgressPhotoResultsCard(kind: kind, frames: frames(for: kind))
                }
            }.padding(20)
        }
        .background(Color.black)
        .navigationTitle("Results")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var weightResults: some View {
        if !weights.isEmpty {
            ContentCard {
                Label("Weight progression", systemImage: "scalemass").font(.headline)
                Chart(weights) { entry in
                    if let weight = entry.weightKg {
                        LineMark(x: .value("Date", entry.day), y: .value("Weight", weight)).foregroundStyle(.mint).interpolationMethod(.catmullRom)
                        PointMark(x: .value("Date", entry.day), y: .value("Weight", weight)).foregroundStyle(.mint)
                    }
                }.frame(height: 210)
                if let latestWeight, let value = latestWeight.weightKg {
                    Text("Latest: \(value, specifier: "%.1f") kg · BMI \(latestBMI.map { String(format: "%.1f", $0) } ?? "—")")
                        .font(.subheadline)
                }
                if let profile {
                    let heightM = profile.heightCm / 100
                    Text("South Asian healthy BMI weight range at your height: \(18.5 * heightM * heightM, specifier: "%.1f")–\(22.9 * heightM * heightM, specifier: "%.1f") kg")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let estimatedGoalDate {
                        Label("Estimated goal date: \(estimatedGoalDate.formatted(date: .long, time: .omitted))", systemImage: "calendar.badge.clock")
                            .font(.subheadline.bold()).foregroundStyle(.mint)
                    } else {
                        Text("A goal-date estimate appears after at least three weight entries spanning seven days show a downward trend.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Forecast uses your recent trend (up to 28 days); it is an estimate, not a promise or medical advice.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func frames(for kind: ProgressPhotoKind) -> [ProgressPhotoFrame] {
        resultEntries.compactMap { entry in
            guard let filename = entry.photoFilename(for: kind) else { return nil }
            return ProgressPhotoFrame(id: entry.id, filename: filename, day: entry.day, weightKg: entry.weightKg)
        }
    }

    private var forecastDate: Date? {
        guard let profile, let latestWeight, let latestValue = latestWeight.weightKg else { return nil }
        let cutoff = Calendar.current.date(byAdding: .day, value: -28, to: latestWeight.day) ?? .distantPast
        let samples = weights.filter { $0.day >= cutoff }.compactMap { entry -> (Double, Double)? in
            guard let value = entry.weightKg else { return nil }
            return (entry.day.timeIntervalSince1970 / 86400, value)
        }
        guard samples.count >= 3,
              let first = weights.filter({ $0.day >= cutoff }).first?.day,
              latestWeight.day.timeIntervalSince(first) >= 7 * 86400 else { return nil }
        let meanX = samples.map(\.0).reduce(0, +) / Double(samples.count)
        let meanY = samples.map(\.1).reduce(0, +) / Double(samples.count)
        let numerator = samples.reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
        let denominator = samples.reduce(0) { $0 + pow($1.0 - meanX, 2) }
        guard denominator > 0 else { return nil }
        let slopeKgPerDay = numerator / denominator
        guard slopeKgPerDay < -0.005 else { return nil }
        if latestValue <= profile.targetWeightKg { return latestWeight.day }
        let days = Int(ceil((latestValue - profile.targetWeightKg) / -slopeKgPerDay))
        guard days >= 0, days < 36500 else { return nil }
        return Calendar.current.date(byAdding: .day, value: days, to: latestWeight.day)
    }
}

private struct ProgressPhotoFrame: Identifiable {
    let id: UUID
    let filename: String
    let day: Date
    let weightKg: Double?
}

private struct ProgressPhotoResultsCard: View {
    let kind: ProgressPhotoKind
    let frames: [ProgressPhotoFrame]
    @State private var collageURL: URL?
    @State private var showingTimelapse = false

    var body: some View {
        ContentCard {
            HStack { Label(kind.rawValue, systemImage: kind.symbol).font(.headline); Spacer(); Text("\(frames.count) photos").font(.caption).foregroundStyle(.secondary) }
            if let latest = frames.last, let image = ProgressPhotoStorage.image(for: latest.filename) {
                Image(uiImage: image).resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 15))
                Text("Latest · \(latest.day.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Add daily \(kind.rawValue.lowercased()) photos to build this timeline.").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                Button { showingTimelapse = true } label: { Label("Timelapse", systemImage: "play.rectangle") }
                    .buttonStyle(.bordered).tint(.mint).disabled(frames.isEmpty)
                Button { collageURL = ProgressCollageRenderer.create(kind: kind, frames: frames) } label: { Label("Create collage", systemImage: "square.grid.2x2") }
                    .buttonStyle(.bordered).tint(.mint).disabled(frames.isEmpty)
            }
            if let collageURL {
                ShareLink(item: collageURL, preview: SharePreview("\(kind.rawValue) progress collage")) {
                    Label("Share collage", systemImage: "square.and.arrow.up")
                }.buttonStyle(.borderless)
            }
        }
        .sheet(isPresented: $showingTimelapse) {
            NavigationStack { ProgressTimelapseView(kind: kind, frames: frames) }
        }
    }
}

private struct ProgressTimelapseView: View {
    @Environment(\.dismiss) private var dismiss
    let kind: ProgressPhotoKind
    let frames: [ProgressPhotoFrame]
    @State private var index = 0
    @State private var playing = false
    private var current: ProgressPhotoFrame? { frames.indices.contains(index) ? frames[index] : nil }

    var body: some View {
        VStack(spacing: 16) {
            if let current, let image = ProgressPhotoStorage.image(for: current.filename) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black).clipShape(RoundedRectangle(cornerRadius: 18)).animation(.easeInOut(duration: 0.2), value: index)
                Text(current.day.formatted(date: .long, time: .omitted) + (current.weightKg.map { " · \(String(format: "%.1f", $0)) kg" } ?? ""))
                    .font(.headline).monospacedDigit()
                Slider(value: Binding(get: { Double(index) }, set: { index = Int($0.rounded()) }), in: 0...Double(max(0, frames.count - 1)), step: 1).tint(.mint)
                HStack {
                    Button { playing.toggle() } label: { Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") }.buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                    Spacer(); Text("\(index + 1) of \(frames.count)").foregroundStyle(.secondary).font(.caption)
                }
            } else { ContentUnavailableView("No photos yet", systemImage: "photo") }
        }.padding(20)
            .navigationTitle("\(kind.rawValue) timelapse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: playing) {
                guard playing, frames.count > 1 else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 850_000_000)
                    if !Task.isCancelled { index = (index + 1) % frames.count }
                }
            }
    }
}

private enum ProgressCollageRenderer {
    static func create(kind: ProgressPhotoKind, frames: [ProgressPhotoFrame]) -> URL? {
        guard !frames.isEmpty else { return nil }
        let columns = 2
        let gutter: CGFloat = 18
        let width: CGFloat = 1000
        let cellWidth = (width - gutter * CGFloat(columns + 1)) / CGFloat(columns)
        let cellHeight: CGFloat = 490
        let rows = Int(ceil(Double(frames.count) / Double(columns)))
        let height = gutter + CGFloat(rows) * (cellHeight + gutter)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        let image = renderer.image { context in
            UIColor.black.setFill(); context.cgContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for (offset, frame) in frames.enumerated() {
                let column = offset % columns; let row = offset / columns
                let x = gutter + CGFloat(column) * (cellWidth + gutter)
                let y = gutter + CGFloat(row) * (cellHeight + gutter)
                let imageRect = CGRect(x: x, y: y, width: cellWidth, height: cellHeight - 46)
                if let photo = ProgressPhotoStorage.image(for: frame.filename) {
                    context.cgContext.saveGState(); context.cgContext.clip(to: imageRect)
                    let ratio = max(imageRect.width / photo.size.width, imageRect.height / photo.size.height)
                    let drawSize = CGSize(width: photo.size.width * ratio, height: photo.size.height * ratio)
                    photo.draw(in: CGRect(x: imageRect.midX - drawSize.width / 2, y: imageRect.midY - drawSize.height / 2, width: drawSize.width, height: drawSize.height))
                    context.cgContext.restoreGState()
                }
                let label = frame.day.formatted(date: .abbreviated, time: .omitted) + (frame.weightKg.map { "  ·  \(String(format: "%.1f", $0)) kg" } ?? "")
                label.draw(in: CGRect(x: x + 4, y: y + cellHeight - 38, width: cellWidth - 8, height: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: UIColor.white])
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RepFlow-\(kind.rawValue.replacingOccurrences(of: " ", with: "-"))-collage-\(UUID().uuidString).jpg")
        guard let data = image.jpegData(compressionQuality: 0.9) else { return nil }
        do { try data.write(to: url, options: .atomic); return url } catch { return nil }
    }
}

private struct ProgressCameraPicker: UIViewControllerRepresentable {
    let kind: ProgressPhotoKind
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCapture: onCapture, onCancel: onCancel) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera; picker.cameraCaptureMode = .photo; picker.showsCameraControls = false
        if kind == .face && UIImagePickerController.isCameraDeviceAvailable(.front) { picker.cameraDevice = .front }
        else if UIImagePickerController.isCameraDeviceAvailable(.rear) { picker.cameraDevice = .rear }
        picker.delegate = context.coordinator
        picker.loadViewIfNeeded()
        let overlay = ProgressCameraGuide(kind: kind, onCapture: { [weak picker] in picker?.takePicture() }, onCancel: onCancel)
        overlay.frame = picker.view.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picker.cameraOverlayView = overlay
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void
        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) { self.onCapture = onCapture; self.onCancel = onCancel }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { onCapture(image) } else { onCancel() }
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onCancel() }
    }
}

private final class ProgressCameraGuide: UIView {
    private let kind: ProgressPhotoKind
    private let onCapture: () -> Void
    private let onCancel: () -> Void
    private let captureButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let titleLabel = UILabel()

    init(kind: ProgressPhotoKind, onCapture: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.kind = kind; self.onCapture = onCapture; self.onCancel = onCancel
        super.init(frame: .zero)
        backgroundColor = .clear; isOpaque = false
        titleLabel.text = "Align \(kind.rawValue.lowercased()) with the guide"
        titleLabel.textColor = .white; titleLabel.font = .boldSystemFont(ofSize: 16); titleLabel.textAlignment = .center
        titleLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45); titleLabel.layer.cornerRadius = 12; titleLabel.clipsToBounds = true
        addSubview(titleLabel)
        cancelButton.setTitle("Cancel", for: .normal); cancelButton.setTitleColor(.white, for: .normal); cancelButton.backgroundColor = UIColor.black.withAlphaComponent(0.5); cancelButton.layer.cornerRadius = 18
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside); addSubview(cancelButton)
        captureButton.setTitle("●", for: .normal); captureButton.setTitleColor(.white, for: .normal); captureButton.titleLabel?.font = .systemFont(ofSize: 54, weight: .regular)
        captureButton.backgroundColor = UIColor.black.withAlphaComponent(0.45); captureButton.layer.cornerRadius = 42; captureButton.addTarget(self, action: #selector(captureTapped), for: .touchUpInside); addSubview(captureButton)
    }
    required init?(coder: NSCoder) { return nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = CGRect(x: 96, y: 46, width: max(100, bounds.width - 112), height: 42)
        cancelButton.frame = CGRect(x: 16, y: 46, width: 70, height: 38)
        captureButton.frame = CGRect(x: (bounds.width - 84) / 2, y: bounds.height - 116, width: 84, height: 84)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setStrokeColor(UIColor.systemMint.withAlphaComponent(0.72).cgColor); context.setLineWidth(3); context.setLineDash(phase: 0, lengths: [9, 7])
        let p: (CGFloat, CGFloat) -> CGPoint = { CGPoint(x: rect.width * $0, y: rect.height * $1) }
        switch kind {
        case .face:
            context.addEllipse(in: CGRect(x: rect.width * 0.31, y: rect.height * 0.19, width: rect.width * 0.38, height: rect.height * 0.48))
            context.move(to: p(0.34, 0.42)); context.addLine(to: p(0.66, 0.42))
        case .body:
            context.addEllipse(in: CGRect(x: rect.width * 0.43, y: rect.height * 0.15, width: rect.width * 0.14, height: rect.height * 0.14))
            context.move(to: p(0.28, 0.34)); context.addLine(to: p(0.72, 0.34)); context.addLine(to: p(0.64, 0.62)); context.addLine(to: p(0.36, 0.62)); context.closePath()
            context.move(to: p(0.31, 0.36)); context.addLine(to: p(0.23, 0.61)); context.move(to: p(0.69, 0.36)); context.addLine(to: p(0.77, 0.61))
            context.move(to: p(0.44, 0.62)); context.addLine(to: p(0.39, 0.88)); context.move(to: p(0.56, 0.62)); context.addLine(to: p(0.61, 0.88))
        case .arms:
            context.move(to: p(0.34, 0.28)); context.addLine(to: p(0.24, 0.48)); context.addLine(to: p(0.28, 0.78)); context.move(to: p(0.66, 0.28)); context.addLine(to: p(0.76, 0.48)); context.addLine(to: p(0.72, 0.78))
            context.move(to: p(0.37, 0.25)); context.addLine(to: p(0.63, 0.25))
        case .legs:
            context.move(to: p(0.38, 0.28)); context.addLine(to: p(0.34, 0.53)); context.addLine(to: p(0.31, 0.88)); context.move(to: p(0.62, 0.28)); context.addLine(to: p(0.66, 0.53)); context.addLine(to: p(0.69, 0.88))
            context.move(to: p(0.34, 0.29)); context.addLine(to: p(0.66, 0.29))
        }
        context.strokePath()
    }
    @objc private func captureTapped() { onCapture() }
    @objc private func cancelTapped() { onCancel() }
}

private func bmiLabel(_ bmi: Double) -> String {
    if bmi < 18.5 { return "Below healthy range" }
    if bmi < 23 { return "Healthy range" }
    if bmi < 27.5 { return "Increased risk range" }
    if bmi < 32.5 { return "High risk range" }
    return "Very high risk range"
}

import SwiftUI
import Foundation
import Combine
import RideCurrentCore

struct CalibrationFlow: Identifiable {
    let id = UUID()
    let snapshot: ControllerState
    let field: RideField
    let initial: Calibration?
}

struct ScanSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var didStart = false

    private var scanTitle: String {
        if model.scanError != nil { return "扫描失败" }
        if model.candidates.isEmpty && model.scanning { return "正在扫描附近车辆…" }
        if model.candidates.isEmpty { return "未找到车辆，请靠近后重试" }
        return "选择车辆序列号"
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    if model.scanning {
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: Theme.accent))
                    } else if model.scanError != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(Theme.danger)
                    } else {
                        Image(systemName: "checkmark.circle")
                            .foregroundColor(Theme.accent)
                    }
                    Text(model.scanMessage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Theme.ink)
                    Spacer()
                    Button("重新扫描") { model.startScan() }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.green)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Theme.soft)

                if model.candidates.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: model.scanError == nil ? "dot.radiowaves.left.and.right" : "exclamationmark.triangle")
                            .font(.system(size: 40, weight: .light))
                            .foregroundColor(model.scanError == nil ? Theme.green.opacity(0.55) : Theme.danger.opacity(0.75))
                        if model.scanError != nil {
                            Text("请检查蓝牙与权限后重试")
                                .font(.system(size: 15))
                                .foregroundColor(Theme.sub)
                                .multilineTextAlignment(.center)
                        } else {
                            Text(model.scanning ? "正在扫描附近车辆…" : "未找到车辆\n请靠近车辆后重试")
                                .font(.system(size: 15))
                                .foregroundColor(Theme.sub)
                                .multilineTextAlignment(.center)
                        }
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(model.candidates) { candidate in
                            Button {
                                model.stopScan()
                                model.connect(candidate)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Theme.green.opacity(0.10))
                                            .frame(width: 40, height: 40)
                                        Image(systemName: "bolt.car")
                                            .font(.system(size: 18))
                                            .foregroundColor(Theme.green)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(candidate.name)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(Theme.ink)
                                        Text("设备标识 \(candidate.id.uuidString.prefix(8))…")
                                            .font(.system(size: 12))
                                            .foregroundColor(Theme.sub)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Theme.sub.opacity(0.6))
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.white)
                        }
                    }
                    .listStyle(.plain)
                    .background(Color.white)
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(scanTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        model.stopScan()
                        dismiss()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear {
            if !didStart {
                didStart = true
                model.startScan()
            }
        }
        .onDisappear {
            model.stopScan()
        }
    }
}

struct KeySheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("仅在本次使用期间保留。清除后使用车端按键配对。")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.sub)

                    TextField("32 或 64 位十六进制", text: $text)
                        .font(.system(size: 15, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .onChange(of: text) { _ in errorMessage = nil }
                        .padding(12)
                        .background(Theme.soft)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(errorMessage == nil ? Theme.line : Theme.danger, lineWidth: 1)
                        )

                    if let errorMessage = errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 13))
                            .foregroundColor(Theme.danger)
                    }

                    Text("密钥仅保存在内存中；应用退出后自动清除。留空并点击「清除」可改用车端按键配对。")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.sub)

                    Button {
                        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if model.changeKey(value) {
                            dismiss()
                        } else {
                            errorMessage = "请输入 32 或 64 位十六进制字符"
                        }
                    } label: {
                        Text("使用")
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Button {
                        if model.changeKey(nil) { dismiss() }
                    } label: {
                        Text("清除密钥")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .padding(18)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("自定义配对密钥")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct TextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let text: String

    var body: some View {
        NavigationView {
            ScrollView {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundColor(Theme.ink)
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct RestoreSheet: View {
    @Environment(\.dismiss) private var dismiss
    let changes: [Calibration]
    let onPick: (Calibration) -> Void

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if changes.isEmpty {
                        Text("暂无可恢复的原值")
                            .font(.system(size: 14))
                            .foregroundColor(Theme.sub)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 40)
                    } else {
                        Text("选择要恢复的首次备份值。写入前仍会再次确认并备份当前配置。")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.sub)
                        ForEach(changes, id: \.field) { change in
                            Button {
                                onPick(change)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(change.field.label)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundColor(Theme.ink)
                                        Text(change.field.describe(change.target))
                                            .font(.system(size: 13))
                                            .foregroundColor(Theme.sub)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Theme.sub.opacity(0.6))
                                }
                                .padding(14)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(Theme.line, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("恢复首次备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct CalibrationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let flow: CalibrationFlow
    let onConfirm: (Calibration) -> Void
    @State private var selected: Calibration?
    @State private var voltageCode: Int?

    init(flow: CalibrationFlow, onConfirm: @escaping (Calibration) -> Void) {
        self.flow = flow
        self.onConfirm = onConfirm
        _selected = State(initialValue: flow.initial)
    }

    private var oldValue: Int { flow.snapshot.info[flow.field] ?? 0 }

    private var title: String {
        if selected != nil { return "确认校准" }
        if flow.field == .dis { return "选择仪表电压" }
        return voltageCode == nil ? "选择计量电压" : "选择容量档"
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private var content: some View {
        if let selected = selected {
            ConfirmCalibrationView(
                change: selected,
                snapshot: flow.snapshot,
                onBack: { self.selected = nil },
                onConfirm: {
                    onConfirm(selected)
                    dismiss()
                }
            )
        } else if flow.field == .dis {
            voltageList
        } else if let voltageCode = voltageCode {
            capacityList(code: voltageCode)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("当前 \(flow.field.describe(oldValue))")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.sub)
                    .padding(.horizontal, 4)
                voltageList
            }
        }
    }

    private var voltageList: some View {
        let isDis = flow.field == .dis
        let indices = RideField.voltages.indices.filter {
            !isDis || RideField.voltages[$0] != flow.field.voltage(oldValue)
        }
        return VStack(spacing: 10) {
            if isDis {
                Text("当前 \(flow.field.describe(oldValue))")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            ForEach(indices, id: \.self) { index in
                let voltage = RideField.voltages[index]
                Button {
                    if isDis {
                        if let target = CalibrationEncoding.dashboardTarget(old: oldValue, voltageIndex: index) {
                            selected = Calibration(field: .dis, target: target)
                        }
                    } else {
                        voltageCode = index
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(voltage) V")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(Theme.ink)
                            if !isDis {
                                Text("继续选择容量档")
                                    .font(.system(size: 12))
                                    .foregroundColor(Theme.sub)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.sub.opacity(0.6))
                    }
                    .padding(14)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Theme.line, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func capacityList(code: Int) -> some View {
        let targets = (0..<16).compactMap { slot in
            CalibrationEncoding.meterTarget(slot: slot, voltageIndex: code)
        }.filter { $0 != oldValue }
        return VStack(spacing: 10) {
            Button {
                voltageCode = nil
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                    Text("重新选择电压档")
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Theme.green)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
            .buttonStyle(.plain)

            if targets.isEmpty {
                Text("没有其他容量档位")
                    .font(.system(size: 14))
                    .foregroundColor(Theme.sub)
                    .padding(.top, 20)
            } else {
                ForEach(targets, id: \.self) { target in
                    Button {
                        selected = Calibration(field: .profile, target: target)
                    } label: {
                        HStack {
                            Text(RideField.profile.describe(target))
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(Theme.ink)
                            Spacer()
                            Text(String(format: "0x%02X", target))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(Theme.sub)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Theme.sub.opacity(0.6))
                        }
                        .padding(13)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.line, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct ConfirmCalibrationView: View {
    let change: Calibration
    let snapshot: ControllerState
    let onBack: () -> Void
    let onConfirm: () -> Void

    private let persistent: Bool
    private let extra: Bool
    private let oldValue: Int
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    @State private var remaining: Int
    @State private var checked = false
    @State private var showFinalConfirm = false

    init(change: Calibration, snapshot: ControllerState, onBack: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.change = change
        self.snapshot = snapshot
        self.onBack = onBack
        self.onConfirm = onConfirm
        let isPersistent = change.field == .dis
        let old = snapshot.info[change.field] ?? 0
        let observed: Set<Int> = [0xC1, 0xC2, 0x51, 0x52, 0x53]
        self.persistent = isPersistent
        self.oldValue = old
        self.extra = isPersistent && (!observed.contains(old) || !observed.contains(change.target))
        _remaining = State(initialValue: isPersistent ? 30 : 3)
    }

    private var summary: String {
        let name = snapshot.name ?? "—"
        let oldHex = String(format: "0x%02X", oldValue)
        let newHex = String(format: "0x%02X", change.target)
        return "\(name) · \(change.field.label)\n\(change.field.describe(oldValue)) → \(change.field.describe(change.target))\n\(oldHex) → \(newHex)"
    }

    private var risk: String {
        if persistent {
            return "持久配置可能在断电后保留。旧车型上曾出现计量模块损坏、车辆无法启动的情况。"
        }
        return "计量档位断电后可能恢复。档位与电池不符会导致电量和续航显示异常。"
    }

    private var checkText: String {
        extra ? "我确认使用未验证编码并了解风险" : "我已核对电池规格并了解风险"
    }

    private var primaryText: String {
        if remaining > 0 { return "\(remaining) s" }
        return persistent ? "继续" : "写入"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                onBack()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                    Text("返回上一步")
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Theme.green)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 8) {
                Text(summary)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Theme.ink)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Text(risk)
                    .font(.system(size: 13))
                    .foregroundColor(Theme.danger)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text("写前将自动备份原值。")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.sub)
            }
            .padding(15)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Theme.line, lineWidth: 1)
            )

            Button {
                checked.toggle()
            } label: {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 20))
                        .foregroundColor(checked ? Theme.accent : Theme.sub)
                    Text(checkText)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Theme.ink)
                        .multilineTextAlignment(.leading)
                    Spacer()
                }
                .padding(13)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)

            if showFinalConfirm {
                VStack(alignment: .leading, spacing: 10) {
                    Text(extra ? "含未验证编码，仍要写入？" : "写入仪表持久配置？")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Text(summary)
                        .font(.system(size: 13))
                        .foregroundColor(Theme.sub)
                        .lineSpacing(3)
                    HStack(spacing: 10) {
                        Button("取消") { showFinalConfirm = false }
                            .buttonStyle(SecondaryButtonStyle())
                        Button {
                            onConfirm()
                        } label: {
                            Text("写入")
                        }
                        .buttonStyle(PrimaryButtonStyle(color: Theme.danger))
                    }
                }
                .padding(15)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(Theme.danger.opacity(0.4), lineWidth: 1)
                )
            } else {
                Button {
                    if persistent {
                        showFinalConfirm = true
                    } else {
                        onConfirm()
                    }
                } label: {
                    Text(primaryText)
                }
                .buttonStyle(PrimaryButtonStyle(color: persistent ? Theme.amber : Theme.green))
                .disabled(remaining > 0 || !checked)
                .opacity(remaining > 0 || !checked ? 0.4 : 1)
            }

            Text(persistent
                 ? "仪表配置属于持久配置，请确认车辆电池规格与目标电压一致。"
                 : "计量档位可能在断电后恢复，写入后会自动回读两次并重新读取车辆信息。")
                .font(.system(size: 12))
                .foregroundColor(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onReceive(timer) { _ in
            if remaining > 0 { remaining -= 1 }
        }
    }
}
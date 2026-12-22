import SwiftUI
import RideCurrentCore

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var page = 0
    @State private var showScan = false
    @State private var showKey = false
    @State private var showDiagnose = false
    @State private var diagnoseText = ""
    @State private var restoreChanges: [Calibration] = []
    @State private var showRestore = false
    @State private var calibrationFlow: CalibrationFlow?
    @State private var showApplyAlert = false
    @State private var applyTarget: Int?
    @State private var applyMessage = ""

    private let tabs: [(String, String)] = [
        ("车辆信息", "gauge"),
        ("功能调整", "slider.horizontal.3"),
        ("设置", "gearshape")
    ]

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                tabBar
                ScrollView {
                    VStack(spacing: 14) {
                        switch page {
                        case 0: vehiclePage
                        case 1: adjustPage
                        default: settingsPage
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                }
                .animation(.easeInOut(duration: 0.18), value: page)
            }
        }
        .sheet(isPresented: $showScan) { ScanSheet() }
        .sheet(isPresented: $showKey) { KeySheet() }
        .sheet(isPresented: $showDiagnose) { TextSheet(title: "只读诊断", text: diagnoseText) }
        .sheet(isPresented: $showRestore) {
            RestoreSheet(changes: restoreChanges) { change in
                let snapshot = model.state
                showRestore = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                    calibrationFlow = CalibrationFlow(snapshot: snapshot, field: change.field, initial: change)
                }
            }
        }
        .sheet(item: $calibrationFlow) { flow in
            CalibrationSheet(flow: flow) { change in
                guard model.state.ready,
                      model.state.name == flow.snapshot.name,
                      model.state.info[change.field] == flow.snapshot.info[change.field] else { return }
                model.calibrate(change)
            }
        }
        .alert("应用 \(applyTarget ?? 0) A？", isPresented: $showApplyAlert) {
            Button("取消", role: .cancel) {}
            Button("写入") {
                if let target = applyTarget { model.apply(target: target) }
            }
        } message: {
            Text(applyMessage)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.green.opacity(0.12))
                    .frame(width: 42, height: 42)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Theme.green)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("闪骑调教")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(Theme.ink)
                Text("RIDECURRENT · EV CONTROLLER CONSOLE")
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(Theme.sub)
            }
            Spacer()
            Text("iOS")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.green)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.green.opacity(0.10))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(0..<tabs.count, id: \.self) { index in
                let item = tabs[index]
                Button {
                    page = index
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.1)
                            .font(.system(size: 14, weight: .semibold))
                        Text(item.0)
                            .font(.system(size: 14, weight: page == index ? .semibold : .regular))
                    }
                    .foregroundColor(page == index ? .white : Theme.sub)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(page == index ? Theme.green : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.85))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.line, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    // MARK: - 车辆信息

    @ViewBuilder
    private var vehiclePage: some View {
        connectionCard
        if model.state.name == nil {
            keyCard
            Text("首次连接时，选择车辆序列号并按提示在车上确认。已有配对密钥可在扫描前填入。")
                .font(.system(size: 13))
                .foregroundColor(Theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
        infoCard
    }

    private var connectionCard: some View {
        let connecting = model.state.name != nil && model.state.message == "正在连接车辆…"
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("蓝牙连接")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.72))
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.state.name == nil ? Color.white.opacity(0.45) : (connecting ? Color(red: 1.0, green: 0.82, blue: 0.35) : Color(red: 0.45, green: 0.95, blue: 0.72)))
                        .frame(width: 8, height: 8)
                    Text(model.state.name == nil ? "未连接" : (connecting ? "连接中" : "已连接"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.88))
                }
            }
            Text(model.state.name ?? "未连接车辆")
                .font(.system(size: 25, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(model.state.message)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if model.state.name == nil {
                    showScan = true
                } else {
                    model.disconnect()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: model.state.name == nil ? "antenna.radiowaves.left.and.right" : "xmark.circle")
                    Text(model.state.name == nil ? "扫描车辆" : "断开连接")
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Theme.greenDark)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [Theme.green, Theme.greenDark],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Theme.green.opacity(0.25), radius: 12, x: 0, y: 6)
    }

    private var keyCard: some View {
        Button {
            showKey = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "key.fill")
                Text(model.state.manual ? "已设置密钥 · 修改或清除" : "使用自定义密钥")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(Theme.green)
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.line, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "车辆信息")
            Text(model.state.summary)
                .font(.system(size: 14))
                .foregroundColor(Theme.ink)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button {
                    model.refresh()
                } label: {
                    Label("重新读取", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!model.state.ready)
                .opacity(model.state.ready ? 1 : 0.4)

                Button {
                    diagnoseText = model.diagnoseText()
                    showDiagnose = true
                } label: {
                    Label("只读诊断", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(!model.state.ready)
                .opacity(model.state.ready ? 1 : 0.4)
            }
        }
        .card()
    }

    // MARK: - 功能调整

    @ViewBuilder
    private var adjustPage: some View {
        if model.state.name == nil {
            VStack(spacing: 10) {
                Image(systemName: "bolt.car")
                    .font(.system(size: 32, weight: .regular))
                    .foregroundColor(Theme.sub.opacity(0.7))
                Text("请先在「车辆信息」中连接车辆")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.ink)
                Text(model.state.message)
                    .font(.system(size: 13))
                    .foregroundColor(Theme.sub)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 34)
            .card()
        } else {
            Text("\(model.state.name ?? "") · \(model.state.message)")
                .font(.system(size: 12.5))
                .foregroundColor(Theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
        meterCard
        currentCard
    }

    private var meterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "仪表调整")
            VStack(alignment: .leading, spacing: 10) {
                Text(model.state.detail(.dis))
                    .font(.system(size: 14))
                    .foregroundColor(Theme.ink)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                Text(model.state.detail(.profile))
                    .font(.system(size: 14))
                    .foregroundColor(Theme.ink)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(13)
            .background(Theme.soft)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            let disEditable = model.state.canEdit(.dis)
            let profileEditable = model.state.canEdit(.profile)
            Button {
                calibrationFlow = CalibrationFlow(snapshot: model.state, field: .dis, initial: nil)
            } label: {
                Label("调整仪表电压", systemImage: "bolt.badge.clock")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(!disEditable)
            .opacity(disEditable ? 1 : 0.4)

            Button {
                calibrationFlow = CalibrationFlow(snapshot: model.state, field: .profile, initial: nil)
            } label: {
                Label("校准计量模块", systemImage: "battery.75")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(!profileEditable)
            .opacity(profileEditable ? 1 : 0.4)

            let canRestore = !model.state.restorable.isEmpty
            Button {
                restoreChanges = model.state.restorable
                showRestore = true
            } label: {
                Label("恢复原值", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(!canRestore)
            .opacity(canRestore ? 1 : 0.4)
        }
        .card()
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { Double(model.state.target ?? CurrentRegister.range.lowerBound) },
            set: { model.select(Int($0.rounded())) }
        )
    }

    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "控制器调整 · 最大电流", trailing: "读取/调整控制器最大电流")
            Text("控制器读数　\(model.state.reading.map { String($0) } ?? "—") A")
                .font(.system(size: 13))
                .foregroundColor(Theme.sub)

            HStack(spacing: 12) {
                Button {
                    model.select((model.state.target ?? CurrentRegister.range.lowerBound) - 1)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(Theme.green)
                        .frame(width: 46, height: 46)
                        .background(Theme.soft)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.state.editable || (model.state.target ?? 40) <= CurrentRegister.range.lowerBound)
                .opacity(!model.state.editable || (model.state.target ?? 40) <= CurrentRegister.range.lowerBound ? 0.35 : 1)

                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.state.target.map { String($0) } ?? "—")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundColor(Theme.ink)
                    Text("A")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Theme.sub)
                }
                Spacer()

                Button {
                    model.select((model.state.target ?? CurrentRegister.range.lowerBound) + 1)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(Theme.green)
                        .frame(width: 46, height: 46)
                        .background(Theme.soft)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.state.editable || (model.state.target ?? 40) >= CurrentRegister.range.upperBound)
                .opacity(!model.state.editable || (model.state.target ?? 40) >= CurrentRegister.range.upperBound ? 0.35 : 1)
            }

            Slider(value: sliderBinding, in: 40...85, step: 1)
                .accentColor(Theme.accent)
                .disabled(!model.state.editable)
            HStack {
                Text("40 A")
                Spacer()
                Text("85 A")
            }
            .font(.system(size: 12))
            .foregroundColor(Theme.sub)

            Button {
                guard let target = model.state.target else { return }
                applyTarget = target
                applyMessage = "车辆 \(model.state.name ?? "—")\n最大电流：\(model.state.reading.map { "\($0)" } ?? "—") A → \(target) A"
                showApplyAlert = true
            } label: {
                Label("应用设置", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!model.state.canWrite)
            .opacity(model.state.canWrite ? 1 : 0.35)
        }
        .card()
    }

    // MARK: - 设置

    @ViewBuilder
    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Special Thanks")
            Text("""
            极光枫叶good · NYK555/BFGCalibration
            Android 校准流程与兼容性研究（Apache 2.0）
            https://github.com/NYK555/BFGCalibration

            sunce66666666 · 九号 BFG 电量校准研究（MIT）
            https://github.com/sunce66666666/Ninebot-BFG-Calibration

            deepplayer · BFGCalibration
            https://github.com/deepplayer/BFGCalibration

            Google · Material Design Icons（Apache 2.0）
            https://github.com/google/material-design-icons
            """)
            .font(.system(size: 13))
            .foregroundColor(Theme.ink)
            .lineSpacing(4)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()

        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "免责声明")
            Text("""
            仅供个人学习和研究，请只在本人拥有或已获授权的车辆上使用，并遵守当地法规。请在车辆停稳后操作。

            仪表配置可能断电保持，错误设置可能导致电量显示异常、计量模块损坏或车辆无法启动。调高电流可能造成过热、设备损坏或人身伤害。本应用不保证兼容特定车型或固件。

            原值备份仅保存在本机。卸载会删除备份，不会恢复车辆设置。
            """)
            .font(.system(size: 13))
            .foregroundColor(Theme.ink)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()

        VStack(spacing: 6) {
            Text("闪骑调教 · iOS 移植版")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.ink)
            Text("移植自 KanameRana0222/RideCurrent（Apache-2.0）")
                .font(.system(size: 12))
                .foregroundColor(Theme.sub)
            Text("本应用未连接九号官方服务，仅供学习研究。")
                .font(.system(size: 12))
                .foregroundColor(Theme.sub)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}
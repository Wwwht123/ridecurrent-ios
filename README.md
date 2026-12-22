# RideCurrent iOS

把 [KanameRana0222/RideCurrent](https://github.com/KanameRana0222/RideCurrent)（闪骑调校，Android/Kotlin）移植为 iOS 原生应用：SwiftUI + CoreBluetooth，无第三方依赖。

## 功能

- BLE 扫描、Nordic UART 连接与 Enc2 配对/认证
- 读取控制器最大电流（40–85 A）并在回读核对后写入
- 读取仪表/计量字段，调整仪表电压、校准计量模块、恢复首次备份
- 兼容性校验与只读诊断
- 首次备份保存在本机 UserDefaults

## 结构

- `Packages/RideCurrentCore`：协议、字段表、车辆信息校验、会话状态机，带 XCTest 协议向量测试
- `App/`：SwiftUI 界面、CoreBluetooth 传输与 ViewModel
- `.github/workflows/build-ipa.yml`：macOS runner 上跑核心测试并产出未签名 IPA

## 本地构建

```bash
cd Packages/RideCurrentCore && swift test
cd ../.. && xcodegen generate
open RideCurrent.xcodeproj
```

## 说明

- 协议与校准逻辑移植自上游 Android 项目（Apache-2.0），原始协议向量测试已复刻到 `VehicleSessionTests.swift`。
- 上游 README 主要面向 M5 闪骑 / M3 闪骑 / MZ330 闪骑；兼容性仍需实车验证，请只在本人拥有或获授权的车辆上操作。
- iOS 不提供 Android 那样的蓝牙 MAC 地址，扫描列表显示设备序列号与 CoreBluetooth 标识。
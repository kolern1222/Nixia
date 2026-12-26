import SwiftUI

// 统一暖纸石墨视觉令牌（借鉴 CrossNode 1px 细结构线 + 高对比墨底主按钮 + 克制语义色原则）
enum NixiaTheme {
    static let canvas=cream
    static let surface=oatColor(0xfffefd)
    static let subtle=oatColor(0xf6f0e7)
    static let pill=oatColor(0xf2e9dd)
    static let hairline=oatColor(0xe5d6c5)

    static let inkButton=oatColor(0x231c18)
    static let inkButtonPressed=oatColor(0x3a2f28)

    static let ok=sage
    static let active=rust
    static let warn=oatColor(0xc4821c)
    static let danger=oatColor(0xc53b3b)
}

struct InkAction:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .font(.system(size:12,weight:.semibold))
            .foregroundStyle(enabled ? Color.white:quiet)
            .padding(.horizontal,14).frame(height:27)
            .background(
                enabled
                    ? (configuration.isPressed ? NixiaTheme.inkButtonPressed:NixiaTheme.inkButton)
                    : NixiaTheme.pill,
                in:Capsule()
            )
    }
}

typealias WarmAction = InkAction

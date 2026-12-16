import SwiftUI

struct ModuleCardView: View {
    let module: any NotchModule

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(module.title, systemImage: module.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.72))
                .accessibilityAddTraits(.isHeader)
            module.makeExpandedView()
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.083), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.075)))
    }
}

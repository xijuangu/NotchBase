import NotchBaseSDK
import SwiftUI

struct ListCard: View {
    @ObservedObject var model: PagesModule
    private let slots = 2

    var body: some View {
        let count = (model.items.count + slots - 1) / slots
        VStack(alignment: .leading) {
            CardPageRows(slots: slots) {
                ForEach(model.items.dropFirst(model.page * slots).prefix(slots), id: \.self) { item in
                    Text(item).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Spacer()
                CardPageControls(subject: "清单", page: model.page, count: count) { next in
                    model.page = (model.page + (next ? 1 : count - 1)) % count
                }
            }
        }
        .animateChange(.feedback, for: model.page)
    }
}

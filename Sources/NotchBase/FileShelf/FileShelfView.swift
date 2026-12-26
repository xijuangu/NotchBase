import AppKit
import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

struct FileShelfView: View {
    @ObservedObject var model: FileShelfModule
    @State private var explaining = false

    var body: some View {
        VStack(spacing: 5) {
            if model.files.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(.mint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text("拖入文件或文件夹").font(.system(size: 12, weight: .medium))
                            transferInfo
                        }
                        Text(model.options.restoreOnLaunch ? "只保存路径，下次启动时恢复列表" : "临时记录路径，退出应用时清空")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    NotchButton(title: "添加文件", action: model.chooseFiles)
                }
                .padding(.horizontal, 12).frame(minHeight: 58)
                .background(.mint.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.mint.opacity(0.32), style: StrokeStyle(dash: [5, 4])))
            } else {
                CardPageRows(slots: min(model.files.count, model.pageSize), allowsColumns: true) {
                    ForEach(model.visibleFiles, id: \.path) { url in
                        // 先移除旧行的原生拖动区域，再淡入新项，避免拖到上一组的文件。
                        fileRow(url).transition(.asymmetric(insertion: .opacity, removal: .identity))
                    }
                }
                footer
            }
            if explaining {
                Text(model.transferHelp)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(7)
            }
            if let warning = model.snapshotWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
        .animateChange(.layout, for: explaining)
        .animateChange(.layout, for: model.visibleFiles)
        .animateChange(.feedback, for: model.unavailable)
        .animateChange(.feedback, for: model.confirmingClear)
        .animateChange(.layout, for: model.options.showsFolder)
    }

    private var transferInfo: some View {
        Button { explaining.toggle() } label: {
            Image(systemName: explaining ? "info.circle.fill" : "info.circle")
                .font(.system(size: 13)).foregroundStyle(explaining ? Color.mint : .secondary)
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .help(model.transferHelp)
        .accessibilityLabel(explaining ? "收起中转说明" : "了解文件中转")
    }

    private func fileRow(_ url: URL) -> some View {
        let missing = url == model.unavailable
        let parent = url.deletingLastPathComponent().lastPathComponent
        let folder = parent.isEmpty ? "/" : parent
        let filename = url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent
        let hint = "找不到原文件，请检查位置或重新拖入"
        let name = model.options.showsFolder ? url.path : filename
        return HStack(spacing: 6) {
            HStack(spacing: 9) {
                if missing {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).frame(width: 26, height: 26)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().frame(width: 26, height: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(filename).font(.system(size: 12, weight: .medium))
                    if missing {
                        Text(hint).font(.system(size: 11)).foregroundStyle(.orange)
                    } else if model.options.showsFolder {
                        Text(folder).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .overlay(dragHandle([url]))
            .help(missing ? hint + " · " + name : "拖出 " + name).privacySensitive()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.options.showsFolder ? filename + "，所在文件夹 " + folder : filename)
            .accessibilityValue(missing ? hint : "可拖出")
            .accessibilityAction(named: "在访达中显示") { model.showInFinder(url) }
            Menu {
                Button("在访达中显示") { model.showInFinder(url) }
                Divider()
                Button("移出列表，保留原文件") { model.remove([url]) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 24, height: 24)
            .accessibilityLabel(filename + " 的更多操作").help("在访达中显示或移出列表")
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if model.confirmingClear {
                Text("清空 \(model.files.count) 项？原文件会保留")
                Spacer(minLength: 0)
                Button("确认清空", action: model.confirmClear).foregroundStyle(.orange)
                Button("取消", action: model.cancelClear).frame(minWidth: 48)
            } else {
                IconButton(systemName: "plus", accessibilityLabel: "添加文件", action: model.chooseFiles)
                if model.files.count > 1 {
                    ViewThatFits(in: .horizontal) {
                        Label("拖出全部 \(model.files.count) 项", systemImage: "arrow.up.forward.square")
                        Text("拖出 \(model.files.count) 项")
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .padding(.horizontal, 7).frame(height: 24)
                    .foregroundStyle(.mint)
                    .background(.mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(dragHandle(model.files))
                    .accessibilityLabel("拖出全部 \(model.files.count) 项")
                    .help("按住此处拖出列表中的全部文件")
                } else {
                    Text("按住文件名拖到目标位置").foregroundStyle(.secondary)
                }
                transferInfo
                Spacer(minLength: 0)
                if model.pageCount > 1 {
                    CardPageControls(subject: "文件", page: model.page, count: model.pageCount, turn: model.movePage)
                }
                if model.files.count > 1 {
                    Button("清空列表", action: model.requestClear)
                        .fixedSize().foregroundStyle(.secondary).help("清空中转列表，保留原文件")
                }
            }
        }
        .frame(height: 24)
        .font(.system(size: 11, weight: .medium))
        .buttonStyle(IslandPressStyle()).lineLimit(1).minimumScaleFactor(0.8)
    }

    private func dragHandle(_ urls: [URL]) -> some View {
        FileDragHandle(urls: urls,
            onCompletion: { model.finishDrag($0, copied: $1) },
            onMissingFile: model.reportMissingFile)
    }
}

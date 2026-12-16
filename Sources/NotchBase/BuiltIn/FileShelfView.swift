import AppKit
import SwiftUI

struct FileShelfView: View {
    @ObservedObject var model: FileShelfModule
    @State private var page = 0
    private let pageSize = 3
    private var lastPage: Int { max(0, (model.files.count - 1) / pageSize) }
    private var index: Int { min(page, lastPage) }
    private var visibleFiles: ArraySlice<URL> {
        model.files.dropFirst(index * pageSize).prefix(pageSize)
    }

    var body: some View {
        VStack(spacing: 7) {
            if model.files.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.doc")
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(.mint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("把文件或文件夹拖到刘海").font(.system(size: 12, weight: .medium))
                        Text("退出应用时清空临时列表").font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    NotchButton(title: "选择文件", action: model.chooseFiles)
                }
                .frame(maxWidth: .infinity, minHeight: 68)
                .background(.mint.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.mint.opacity(0.32), style: StrokeStyle(dash: [5, 4])))
            } else {
                ForEach(visibleFiles, id: \.path) { url in
                    fileRow(url).transition(.opacity)
                }
                footer
            }
            if let message = model.message {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text(message).font(.system(size: 11))
                    Spacer()
                    IconButton(systemName: "xmark", accessibilityLabel: "关闭提示") { model.message = nil }
                }
            }
        }
        .animateChange(.layout, for: visibleFiles)
        .animateChange(.feedback, for: model.message)
        .animateChange(.layout, for: model.options.showsFolder)
        .onChange(of: model.files) { old, new in
            page = new.count >= old.count ? 0 : min(page, lastPage)
        }
    }

    private func fileRow(_ url: URL) -> some View {
        HStack(spacing: 5) {
            HStack(spacing: 9) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if model.options.showsFolder {
                        let folder = url.deletingLastPathComponent().lastPathComponent
                        Text(folder.isEmpty ? "/" : folder).font(.system(size: 10))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .overlay(dragHandle([url]))
            .help("拖出 " + url.path)
            IconButton(systemName: "folder", accessibilityLabel: "在访达中显示 " + url.lastPathComponent) {
                if FileManager.default.fileExists(atPath: url.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } else {
                    model.reportMissingFile()
                }
            }
            IconButton(systemName: "xmark", accessibilityLabel: "从中转列表移除 " + url.lastPathComponent) {
                model.remove([url])
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            IconButton(systemName: "plus", accessibilityLabel: "选择文件", action: model.chooseFiles)
            Text("\(model.files.count) 项").foregroundStyle(.secondary).monospacedDigit()
            if model.files.count > 1 {
                Label("拖出全部", systemImage: "arrow.up.forward.square")
                    .padding(.horizontal, 6).frame(height: 24)
                    .foregroundStyle(.mint)
                    .background(.mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(dragHandle(model.files))
                    .help("按住此处拖出所有文件")
            }
            Spacer(minLength: 0)
            if lastPage > 0 {
                IconButton(systemName: "chevron.left", accessibilityLabel: "上一组文件") {
                    page = index == 0 ? lastPage : index - 1
                }
                Text("\(index + 1) / \(lastPage + 1)").monospacedDigit()
                IconButton(systemName: "chevron.right", accessibilityLabel: "下一组文件") {
                    page = index == lastPage ? 0 : index + 1
                }
            }
            Button("清空列表") { model.remove(model.files) }
                .buttonStyle(IslandPressStyle()).foregroundStyle(.secondary)
                .help("只清空临时引用，保留原文件")
        }
        .font(.system(size: 11, weight: .medium))
    }

    private func dragHandle(_ urls: [URL]) -> some View {
        FileDragHandle(urls: urls,
            onCompletion: { model.finishDrag($0, copied: $1) },
            onMissingFile: { model.reportMissingFile() })
    }
}

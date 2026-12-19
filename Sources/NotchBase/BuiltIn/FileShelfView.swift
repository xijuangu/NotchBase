import AppKit
import SwiftUI

struct FileShelfView: View {
    @ObservedObject var model: FileShelfModule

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
                ForEach(model.visibleFiles, id: \.path) { url in
                    fileRow(url).transition(.opacity)
                }
                footer
            }
        }
        .animateChange(.layout, for: model.visibleFiles)
        .animateChange(.feedback, for: model.unavailable)
        .animateChange(.layout, for: model.options.showsFolder)
    }

    private func fileRow(_ url: URL) -> some View {
        let missing = url == model.unavailable
        let parent = url.deletingLastPathComponent().lastPathComponent
        let folder = parent.isEmpty ? "/" : parent
        let filename = url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent
        return HStack(spacing: 5) {
            HStack(spacing: 9) {
                if missing {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).frame(width: 26, height: 26)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().frame(width: 26, height: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(filename)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if missing {
                        Text("无法访问，请重试或移除后重新拖入")
                            .font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1)
                    } else if model.options.showsFolder {
                        Text(folder).font(.system(size: 10))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .overlay(dragHandle([url]))
            .help("拖出 " + url.path)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.options.showsFolder ? filename + "，所在文件夹 " + folder : filename)
            .accessibilityValue(missing ? "无法访问，请重试或移除后重新拖入" : "可拖出")
            .accessibilityAction(named: "在访达中显示") { model.showInFinder(url) }
            IconButton(systemName: "folder", accessibilityLabel: "在访达中显示 " + filename) {
                model.showInFinder(url)
            }
            IconButton(systemName: "xmark", accessibilityLabel: "从中转列表移除 " + filename) {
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
            if model.pageCount > 1 {
                IconButton(systemName: "chevron.left", accessibilityLabel: "上一组文件") {
                    model.movePage(forward: false)
                }
                Text("\(model.page + 1) / \(model.pageCount)").monospacedDigit()
                    .accessibilityLabel("文件分组")
                    .accessibilityValue("第 \(model.page + 1) 组，共 \(model.pageCount) 组")
                    .accessibilityAdjustableAction { direction in
                        model.movePage(forward: direction == .increment)
                    }
                IconButton(systemName: "chevron.right", accessibilityLabel: "下一组文件") {
                    model.movePage(forward: true)
                }
            }
            Button("清空列表", action: model.clear)
                .buttonStyle(IslandPressStyle()).foregroundStyle(.secondary)
                .help("只清空临时引用，保留原文件")
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    private func dragHandle(_ urls: [URL]) -> some View {
        FileDragHandle(urls: urls,
            onCompletion: { model.finishDrag($0, copied: $1) },
            onMissingFile: model.reportMissingFile)
    }
}

import Foundation
import SnapClipCore

extension L10n {
    enum Capture {
        static let restore = L10n.text("capture.restore", "⌘Z 恢复原选区")
        static let fullWindow = L10n.text("capture.fullWindow", "⌥ 选整窗")
        static let fullWindowHelp = L10n.text("capture.fullWindowHelp", "按住 Option 选取整个窗口")
        static let copying = L10n.text("capture.copying", "复制中…")
        static let preparingSave = L10n.text("capture.preparingSave", "准备保存…")
        static let creatingPin = L10n.text("capture.creatingPin", "生成贴图…")
        static let preparingRecognition = L10n.text("capture.preparingRecognition", "准备识别…")
        static let cancel = L10n.text("capture.cancel", "Esc 取消")
        static let rectangle = L10n.text("capture.rectangle", "矩形框标注 (1)")
        static let arrow = L10n.text("capture.arrow", "箭头标注 (2)")
        static let freehand = L10n.text("capture.freehand", "自由画笔标注 (3)")
        static let redact = L10n.text("capture.redact", "马赛克 / 高斯模糊 (4)")
        static let undo = L10n.text("capture.undo", "撤销标注 (⌘Z)")
        static let moveBottomRight = L10n.text("capture.moveBottomRight", "移动工具栏到右下角")
        static let moveTopLeft = L10n.text("capture.moveTopLeft", "移动工具栏到左上角")
        static let savePNG = L10n.text("capture.savePNG", "保存为 PNG (S)")
        static let pin = L10n.text("capture.pin", "贴图到桌面 (P)")
        static let copy = L10n.text("capture.copy", "复制到剪贴板")
        static let copyHelp = L10n.text("capture.copyHelp", "复制到剪贴板 (↵)")
        static let reselect = L10n.text("capture.reselect", "重新框选")
        static let reselectHelp = L10n.text("capture.reselectHelp", "确认新选区前可按 ⌘Z 恢复原选区")
        static let recognizeText = L10n.text("capture.recognizeText", "识别文字 (O)")
        static let recognizeCodes = L10n.text("capture.recognizeCodes", "识别二维码 (Q)")

        static func previewFailed(_ mode: String) -> String {
            L10n.text("capture.previewFailed", "\(mode)预览失败，暂以实色覆盖")
        }

        static func applyMode(_ mode: String) -> String {
            L10n.text("capture.applyMode", "仅对新笔画使用\(mode)")
        }

        static func loadingPreview(_ mode: String) -> String {
            L10n.text("capture.loadingPreview", "\(mode)预览加载中")
        }

        static func strokeSize(_ width: CGFloat, brush: Bool) -> String {
            let points = Double(width).formatted(.number.locale(L10n.locale))
            return brush
                ? L10n.text("capture.brushDiameter", "笔刷直径 \(points) pt")
                : L10n.text("capture.lineWidth", "线宽 \(points) pt")
        }
    }

    enum Pin {
        static let compactHelp = L10n.text("pin.compactHelp", "拖动移动贴图，单击打开快捷菜单，右键查看更多操作")
        static let copy = L10n.text("pin.copy", "复制 (⌘C)")
        static let savePNG = L10n.text("pin.savePNG", "保存为 PNG… (⌘S)")
        static let zoomIn = L10n.text("pin.zoomIn", "放大 (⌘+)")
        static let zoomOut = L10n.text("pin.zoomOut", "缩小 (⌘-)")
        static let resetSize = L10n.text("pin.resetSize", "重置默认尺寸")
        static let opacity = L10n.text("pin.opacity", "透明度")
        static let close = L10n.text("pin.close", "关闭贴图")
        static let closeHelp = L10n.text("pin.closeHelp", "关闭贴图 (Esc)")
        static let imageCopied = L10n.text("pin.imageCopied", "贴图已复制到剪贴板")
        static let textCopied = L10n.text("pin.textCopied", "文本已复制到剪贴板")

        private static let fullScale = percentage(1)
        static let resetZoom = L10n.text("pin.resetZoom", "重置缩放 (\(fullScale))")
        static let resetZoomHelp = L10n.text("pin.resetZoomHelp", "点击重置为 \(fullScale) (⌘0 或双击图片)")

        static func resetZoomFrom(_ current: String) -> String {
            L10n.text("pin.resetZoomFrom", "重置为 \(fullScale) (当前 \(current))")
        }

        static func percentage(_ value: CGFloat) -> String {
            Double(value).formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale))
        }
    }

    enum Vision {
        static let textTitle = L10n.text("vision.textTitle", "文字识别")
        static let qrCodeTitle = L10n.text("vision.qrCodeTitle", "二维码识别")
        static let cached = L10n.text("vision.cached", "已缓存")
        static let close = L10n.text("vision.close", "关闭识别结果")
        static let closeHelp = L10n.text("vision.closeHelp", "关闭 (Esc)")
        static let recognizingText = L10n.text("vision.recognizingText", "正在本机识别文字…")
        static let recognizingQRCode = L10n.text("vision.recognizingQRCode", "正在本机识别二维码…")
        static let emptyText = L10n.text("vision.emptyText", "未检测到文字")
        static let emptyQR = L10n.text("vision.emptyQR", "未检测到二维码")
        static let editableText = L10n.text("vision.editableText", "可编辑的识别文字")
        static let copyAllQRCodes = L10n.text("vision.copyAllQRCodes", "复制全部二维码内容")
        static let copyQRCode = L10n.text("vision.copyQRCode", "复制二维码内容")
        static let copyText = L10n.text("vision.copyText", "复制文本")
        static let openFailed = L10n.text("vision.openFailed", "无法打开链接，请复制后重试")
        static let copyItem = L10n.text("vision.copyItem", "复制此条")
        static let copyFailed = L10n.text("vision.copyFailed", "无法写入剪贴板，请重试")

        static func duration(_ milliseconds: Double) -> String {
            let value = milliseconds.formatted(.number.precision(.fractionLength(0)).locale(L10n.locale))
            return L10n.text("vision.duration", "\(value) ms")
        }
    }
}

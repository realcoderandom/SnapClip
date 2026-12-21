import Foundation
import SnapClipCore

extension L10n {
    enum GIF {
        static let record = L10n.text("gif.record", "录制 GIF")
        static let command = L10n.text("gif.command", "录制 GIF (G)")
        static let clearMarks = L10n.text("gif.clearMarks", "请先清空标注")
        static let stop = L10n.text("gif.stop", "停止")
        static let stopRecording = L10n.text("gif.stopRecording", "停止录制")
        static let cancel = L10n.text("gif.cancel", "取消录制")
        static let starting = L10n.text("gif.starting", "准备录制…")
        static let finishing = L10n.text("gif.finishing", "正在生成 GIF…")
        static let preview = L10n.text("gif.preview", "GIF 预览")
        static let save = L10n.text("gif.save", "保存…")
        static let saving = L10n.text("gif.saving", "保存中…")
        static let saved = L10n.text("gif.saved", "GIF 已保存")
        static let discard = L10n.text("gif.discard", "放弃")
        static let retry = L10n.text("gif.retry", "重录")
        static let failed = L10n.text("gif.failed", "录制失败，请重试")
        static let interrupted = L10n.text("gif.interrupted", "录制已中断")
        static let previewFailed = L10n.text("gif.previewFailed", "无法预览 GIF")
        static let saveFailed = L10n.text("gif.saveFailed", "保存失败，请重试")
        static let noSpace = L10n.text("gif.noSpace", "磁盘空间不足")
    }

    enum Capture {
        static let select = L10n.text("capture.select", "选择与移动 (V)")
        static let ellipse = L10n.text("capture.ellipse", "椭圆 (5)")
        static let line = L10n.text("capture.line", "直线 (6)")
        static let text = L10n.text("capture.text", "文字 (T)")
        static let number = L10n.text("capture.number", "序号 (8)")
        static let highlight = L10n.text("capture.highlight", "荧光笔 (9)")
        static let redo = L10n.text("capture.redo", "重做 (⇧⌘Z)")
        static let more = L10n.text("capture.more", "更多")
        static let edit = L10n.text("capture.edit", "编辑")
        static let duplicate = L10n.text("capture.duplicate", "复制一份 (⌘D)")
        static let front = L10n.text("capture.front", "置于顶层")
        static let back = L10n.text("capture.back", "置于底层")
        static let selectAll = L10n.text("capture.selectAll", "全选标注 (⌘A)")
        static let clear = L10n.text("capture.clear", "清空标注")
        static let hide = L10n.text("capture.hide", "隐藏工具栏 (Tab)")
        static let move = L10n.text("capture.move", "移动工具栏")
        static let reset = L10n.text("capture.reset", "重置位置")
        static let fill = L10n.text("capture.fill", "填充")
        static let round = L10n.text("capture.round", "圆角")
        static let dashed = L10n.text("capture.dashed", "虚线")
        static let doubleArrow = L10n.text("capture.doubleArrow", "双向箭头")
        static let box = L10n.text("capture.box", "矩形")
        static let brush = L10n.text("capture.brush", "涂抹")
        static let cover = L10n.text("capture.cover", "实色")
        static let size = L10n.text("capture.size", "大小")
        static let bold = L10n.text("capture.bold", "粗体")
        static let italic = L10n.text("capture.italic", "斜体")
        static let underline = L10n.text("capture.underline", "下划线")
        static let opacity = L10n.text("capture.opacity", "不透明度")
        static let color = L10n.text("capture.color", "颜色")
        static let custom = L10n.text("capture.custom", "自定义颜色")
        static let smaller = L10n.text("capture.smaller", "减小")
        static let larger = L10n.text("capture.larger", "增大")
        static let numberStyle = L10n.text("capture.numberStyle", "序号样式")
        static let restart = L10n.text("capture.restart", "从 1 开始")
        static let done = L10n.text("capture.done", "完成")
        static let circle = L10n.text("capture.circle", "实心圆")
        static let ring = L10n.text("capture.ring", "空心圆")
        static let square = L10n.text("capture.square", "方形")
        static let letters = L10n.text("capture.letters", "字母")
        static let fontSize = L10n.text("capture.fontSize", "字号")
        static let labelInput = L10n.text("capture.labelInput", "标注文字")
        static let restore = L10n.text("capture.restore", "⌘Z 恢复原选区")
        static let fullWindow = L10n.text("capture.fullWindow", "⌥ 选整窗")
        static let fullWindowHelp = L10n.text("capture.fullWindowHelp", "按住 Option 选取整个窗口")
        static let copying = L10n.text("capture.copying", "复制中…")
        static let preparingSave = L10n.text("capture.preparingSave", "准备保存…")
        static let creatingPin = L10n.text("capture.creatingPin", "生成贴图…")
        static let preparingRecognition = L10n.text("capture.preparingRecognition", "准备识别…")
        static let cancel = L10n.text("capture.cancel", "Esc 取消")
        static let rectangle = L10n.text("capture.rectangle", "矩形 (1)")
        static let arrow = L10n.text("capture.arrow", "箭头 (2)")
        static let freehand = L10n.text("capture.freehand", "画笔 (3)")
        static let redact = L10n.text("capture.redact", "打码 (4)")
        static let undo = L10n.text("capture.undo", "撤销 (⌘Z)")
        static let moveBottomRight = L10n.text("capture.moveBottomRight", "移动工具栏到右下角")
        static let moveTopLeft = L10n.text("capture.moveTopLeft", "移动工具栏到左上角")
        static let savePNG = L10n.text("capture.savePNG", "保存 (S)")
        static let pin = L10n.text("capture.pin", "贴图 (P)")
        static let copy = L10n.text("capture.copy", "复制")
        static let copyHelp = L10n.text("capture.copyHelp", "复制 (↵)")
        static let reselect = L10n.text("capture.reselect", "重新框选")
        static let reselectHelp = L10n.text("capture.reselectHelp", "确认新选区前可按 ⌘Z 恢复原选区")
        static let recognizeText = L10n.text("capture.recognizeText", "提取文字 (O)")
        static let recognizeCodes = L10n.text("capture.recognizeCodes", "扫码 (Q)")

        static func previewFailed(_ mode: String) -> String {
            L10n.text("capture.previewFailed", "\(mode)预览失败，暂以实色覆盖")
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
        static let selectText = L10n.text("pin.selectText", "选择图中文字")
        static let liveTextFailed = L10n.text("pin.liveTextFailed", "无法选择图中文字，请尝试「识别文字」")
        static let copySelectedText = L10n.text("pin.copySelectedText", "复制所选文字")
        static let liveTextHelp = L10n.text("pin.liveTextHelp", "拖选文字，按 ⌘C 复制。按住空格键拖动可移动贴图。")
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

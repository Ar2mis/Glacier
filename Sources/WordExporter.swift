import Foundation
import GlacierCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum WordExporter {
    static func xml(_ text: String) -> String {
        // Only allow XML 1.0 valid characters:
        // 0x9, 0xA, 0xD, 0x20-0xD7FF, 0xE000-0xFFFD, 0x10000-0x10FFFF
        let filtered = text.unicodeScalars.filter { scalar in
            let v = scalar.value
            if v == 0x9 || v == 0xA || v == 0xD { return true }
            if (v >= 0x20 && v <= 0xD7FF) || (v >= 0xE000 && v <= 0xFFFD) || (v >= 0x10000 && v <= 0x10FFFF) {
                return v != 0xFFFE && v != 0xFFFF
            }
            return false
        }
        return String(filtered)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
    static func exportEnglish(_ english: String, course: String, id: UUID, directory: URL) throws -> URL {
        guard !english.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CaptionError.message("没有可导出的文字。") }
        let folder = directory.appendingPathComponent(ArchiveText.safeName(course), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("English-\(id.uuidString).docx")
        let content = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>" +
            paragraph(course.isEmpty ? "Lecture transcript" : course) + paragraph("Full saved English transcript. Provisional recognition may contain errors. No AI summary or Chinese translation is included in this offline export.") +
            english.components(separatedBy: "\n").map { paragraph($0) }.joined() + "</w:body></w:document>"
        let types = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"
        let rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
        try StoredZip.archive([("[Content_Types].xml", Data(types.utf8)), ("_rels/.rels", Data(rels.utf8)), ("word/document.xml", Data(content.utf8))]).write(to: output, options: .atomic)
        return output
    }
    private static func paragraph(_ text: String, style: String = "Normal", newPage: Bool = false) -> String {
        "<w:p><w:pPr><w:pStyle w:val=\"\(style)\"/>\(newPage ? "<w:pageBreakBefore/>" : "")</w:pPr>" + runsXML(text) + "</w:p>"
    }

    /// Preserve tabs and embedded line breaks/custom breaks as Word runs (<w:r>). Treat CRLF as a single break.
    private static func runsXML(_ text: String) -> String {
        // Will split for runs on tabs and paragraph line breaks.
        var fragments: [String] = []
        var buffer = ""
        var chars = text.makeIterator()
        var lastWasCR = false
        func flushBuffer() {
            if !buffer.isEmpty {
                fragments.append("<w:t xml:space=\"preserve\">\(xml(buffer))</w:t>")
                buffer.removeAll()
            }
        }
        while let c = chars.next() {
            switch c {
            case "\r":
                flushBuffer(); fragments.append("<w:br/>"); lastWasCR = true
            case "\n":
                if lastWasCR {
                    // CRLF; previous <w:br/> is already emitted
                    lastWasCR = false
                } else {
                    flushBuffer(); fragments.append("<w:br/>")
                }
            case "\t":
                flushBuffer(); fragments.append("<w:tab/>")
                lastWasCR = false
            default:
                buffer.append(c); lastWasCR = false
            }
        }
        flushBuffer()
        return fragments.map { "<w:r>\($0)</w:r>" }.joined()
    }
    private static func markdownText(_ text: String) -> String {
        let punctuation = Set("\\`*_{}[]<>()#+-.!|&~")
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return line.map { punctuation.contains($0) ? "\\" + String($0) : String($0) }.joined()
    }
    private static func markdownTranscript(_ text: String) -> String {
        // A fence longer than any backtick run preserves literal transcript text.
        let longestRun = text.utf8.split(whereSeparator: { $0 != 96 }).map(\.count).max() ?? 0
        let fence = String(repeating: "`", count: max(3, longestRun + 1))
        let separator = text.hasSuffix("\n") ? "" : "\n"
        return "\(fence)\n\(text)\(separator)\(fence)"
    }
    private static func writeMarkdownIfMissing(_ job: ArchiveJob, digest: LectureDigest, nextTo output: URL) throws {
        let companion = output.deletingPathExtension().appendingPathExtension("md")
        guard !FileManager.default.fileExists(atPath: companion.path) else { return }
        let title = job.course.isEmpty ? digest.title : job.course + " " + digest.title
        var sections = ["# " + markdownText(title)]
        if let warning = job.captureWarning {
            sections += ["## 录音恢复说明", markdownText(warning), "以下内容仅覆盖已保存的转录。"]
        }
        sections.append("## 中文课堂总结")
        sections += digest.chineseSummary.map(markdownText)
        sections.append("## Key Knowledge Outline")
        for branch in digest.englishOutline {
            sections.append("### " + markdownText(branch.title))
            sections.append(branch.points.map { "- " + markdownText($0) }.joined(separator: "\n"))
        }
        sections += ["## 完整英文转录", markdownTranscript(job.english), "## 完整中文翻译"]
        let chinese = job.translations.sorted { $0.id < $1.id }.map(\.chinese).joined(separator: "\n\n")
        sections.append(markdownTranscript(chinese))
        try (sections.joined(separator: "\n\n") + "\n").write(to: companion, atomically: true, encoding: .utf8)
    }
    @MainActor static func export(_ job: ArchiveJob, desktop: URL) throws -> URL {
        guard let digest = job.digest, job.parts.map(\.text).joined() == job.english else {
            throw CaptionError.message("文档完整性校验失败，未保存为完整课堂记录。")
        }
        try ArchiveText.validate(.init(translations: job.translations, notes: []), for: job.parts)
        let folder = desktop.appendingPathComponent(ArchiveText.safeName(job.course.isEmpty ? digest.title : job.course), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd HHmmss"
        let name = "\(formatter.string(from: job.created)) \(ArchiveText.safeName(digest.title)) \(job.id.uuidString.prefix(6))"
        let output = folder.appendingPathComponent(name + ".docx")
        if FileManager.default.fileExists(atPath: output.path) {
            try writeMarkdownIfMissing(job, digest: digest, nextTo: output)
            return output
        }
        let working = FileManager.default.temporaryDirectory.appendingPathComponent("lecture-docx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: working) }
        for directory in ["_rels", "word/_rels", "word/media", "docProps"] {
            try FileManager.default.createDirectory(at: working.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        func write(_ path: String, _ content: String) throws {
            try ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" + content).write(to: working.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        let map = try mindMap(digest)
        try map.data.write(to: working.appendingPathComponent("word/media/mindmap.png"))
        let title = job.course.isEmpty ? digest.title : job.course + " " + digest.title
        var body = paragraph(title, style: "Title")
        body += paragraph("\(formatter.string(from: job.created))  来源 \(job.source ?? "Wispr Note")", style: "Subtitle")
        if let warning = job.captureWarning {
            body += paragraph("录音恢复说明", style: "Heading1")
            body += paragraph(warning)
            body += paragraph("以下文档覆盖全部已保存文字，不能保证涵盖中断时尚未识别的音频；末段可能为临时识别结果。")
        }
        body += paragraph("本文件保留全部已保存的英文识别原文，随后提供完整中文翻译。中文课堂总结、思维导图和英文知识点提纲由 AI 根据转录生成，供课后复习；请核对术语和识别错误。")
        body += paragraph("中文课堂总结", style: "Heading1")
        for section in digest.chineseSummary { body += paragraph(section) }
        body += paragraph("思维导图", style: "Heading1")
        // Fit tall maps on a page with room for their heading.
        let scale = min(5_700_000 / map.width, 6_000_000 / map.height)
        let width = Int(map.width * scale)
        let height = Int(map.height * scale)
        body += """
        <w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(width)" cy="\(height)"/><wp:docPr id="1" name="思维导图" title="课堂思维导图" descr="\(xml(digest.mindMap.map { $0.title + "：" + $0.points.joined(separator: "；") }.joined(separator: "。")))"/><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="1" name="mindmap.png"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rIdImage"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(width)" cy="\(height)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
        """
        body += paragraph("Key Knowledge Outline", style: "Heading1")
        for (index, branch) in digest.englishOutline.enumerated() {
            body += paragraph("\(index + 1)  \(branch.title)", style: "Heading2")
            for point in branch.points { body += paragraph("• " + point) }
        }
        body += paragraph("完整英文转录", style: "Heading1", newPage: true)
        for line in job.english.components(separatedBy: .newlines) { body += paragraph(line, style: line.hasPrefix("Speaker ") && line.count < 80 ? "Speaker" : "Normal") }
        body += paragraph("完整中文翻译", style: "Heading1", newPage: true)
        for part in job.translations.sorted(by: { $0.id < $1.id }) {
            for line in part.chinese.components(separatedBy: .newlines) { body += paragraph(line) }
        }
        body += "<w:sectPr><w:footerReference w:type=\"default\" r:id=\"rIdFooter\"/><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1080\" w:right=\"1080\" w:bottom=\"1080\" w:left=\"1080\" w:header=\"500\" w:footer=\"500\"/></w:sectPr>"
        try write("word/document.xml", """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(body)</w:body></w:document>
        """)
        try write("word/styles.xml", """
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="Songti SC"/><w:sz w:val="22"/><w:color w:val="000000"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="300" w:lineRule="auto"/><w:widowControl/></w:pPr></w:pPrDefault></w:docDefaults>
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
        <w:style w:type="paragraph" w:styleId="Speaker"><w:name w:val="Speaker"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/></w:pPr></w:style>
        <w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:after="180"/></w:pPr><w:rPr><w:b/><w:sz w:val="40"/><w:color w:val="000000"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Subtitle"><w:name w:val="Subtitle"/><w:basedOn w:val="Normal"/><w:rPr><w:sz w:val="20"/><w:color w:val="000000"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="240" w:after="160"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="30"/><w:color w:val="000000"/></w:rPr></w:style>
        <w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:keepLines/><w:spacing w:before="180" w:after="100"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="25"/><w:color w:val="000000"/></w:rPr></w:style>
        </w:styles>
        """)
        try write("word/footer1.xml", "<w:ftr xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:p><w:pPr><w:jc w:val=\"center\"/></w:pPr><w:fldSimple w:instr=\"PAGE\"><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>")
        try write("word/_rels/document.xml.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rIdStyles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/><Relationship Id=\"rIdImage\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/mindmap.png\"/><Relationship Id=\"rIdFooter\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer\" Target=\"footer1.xml\"/></Relationships>")
        try write("_rels/.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>")
        try write("[Content_Types].xml", """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/></Types>
        """)
        // The same package writer is used on Mac and iOS, without a shell process.
        let paths = ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "word/styles.xml", "word/footer1.xml", "word/_rels/document.xml.rels", "word/media/mindmap.png"]
        let entries = try paths.map { ($0, try Data(contentsOf: working.appendingPathComponent($0))) }
        try StoredZip.archive(entries).write(to: output, options: .atomic)
        try writeMarkdownIfMissing(job, digest: digest, nextTo: output)
        return output
    }

    @MainActor static func mindMap(_ digest: LectureDigest) throws -> (data: Data, width: Double, height: Double) {
        let width = 1400, height = max(800, digest.mindMap.count * 240 + 80)
        #if os(macOS)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CaptionError.message("思维导图渲染失败。") }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: width, height: height).fill()
        func node(_ rect: NSRect, _ text: String, major: Bool) {
            (major ? NSColor(calibratedRed: 0.9, green: 0.94, blue: 0.98, alpha: 1) : NSColor(calibratedWhite: 0.96, alpha: 1)).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
            let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byWordWrapping
            let inner = rect.insetBy(dx: 16, dy: 12)
            var size: CGFloat = major ? 30 : 28
            var attrs: [NSAttributedString.Key: Any] = [:]
            var bounds = NSRect.zero
            repeat {
                let font = NSFont.systemFont(ofSize: size, weight: major ? .semibold : .regular)
                attrs = [.font: font, .foregroundColor: NSColor.black, .paragraphStyle: style]
                bounds = (text as NSString).boundingRect(with: inner.size, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
                size -= 1
            } while bounds.height > inner.height && size >= 18
            let drawing = NSRect(x: inner.minX, y: inner.midY - bounds.height / 2, width: inner.width, height: bounds.height)
            (text as NSString).draw(with: drawing, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
        }
        func line(_ a: NSPoint, _ b: NSPoint) {
            NSColor(calibratedRed: 0.45, green: 0.55, blue: 0.65, alpha: 1).setStroke()
            let path = NSBezierPath(); path.lineWidth = 3; path.move(to: a)
            path.curve(to: b, controlPoint1: NSPoint(x: (a.x+b.x)/2, y: a.y), controlPoint2: NSPoint(x: (a.x+b.x)/2, y: b.y)); path.stroke()
        }
        let root = NSRect(x: 20, y: Double(height)/2 - 130, width: 240, height: 260)
        for (index, branch) in digest.mindMap.enumerated() {
            let center = Double(height) - 160 - Double(index) * 240
            let branchRect = NSRect(x: 330, y: center - 52, width: 300, height: 104)
            line(NSPoint(x: root.maxX, y: root.midY), NSPoint(x: branchRect.minX, y: center))
            for (pointIndex, point) in branch.points.enumerated() {
                let y = center + Double(branch.points.count - 1) * 38 - Double(pointIndex) * 76
                let leaf = NSRect(x: 710, y: y - 34, width: 665, height: 68)
                line(NSPoint(x: branchRect.maxX, y: center), NSPoint(x: leaf.minX, y: y)); node(leaf, point, major: false)
            }
            node(branchRect, branch.title, major: true)
        }
        node(root, digest.title, major: true)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CaptionError.message("无法生成思维导图图片。") }
        return (png, Double(width), Double(height))
        #else
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let png = renderer.pngData { _ in
            UIColor.white.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: width, height: height))
            func node(_ rect: CGRect, _ text: String, major: Bool) {
                (major ? UIColor(red: 0.9, green: 0.94, blue: 0.98, alpha: 1) : UIColor(white: 0.96, alpha: 1)).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 14).fill()
                let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byWordWrapping
                let inner = rect.insetBy(dx: 16, dy: 12)
                var size: CGFloat = major ? 30 : 28
                var attrs: [NSAttributedString.Key: Any] = [:]
                var bounds = CGRect.zero
                repeat {
                    attrs = [.font: UIFont.systemFont(ofSize: size, weight: major ? .semibold : .regular), .foregroundColor: UIColor.black, .paragraphStyle: style]
                    bounds = (text as NSString).boundingRect(with: inner.size, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
                    size -= 1
                } while bounds.height > inner.height && size >= 18
                (text as NSString).draw(with: CGRect(x: inner.minX, y: inner.midY - bounds.height / 2, width: inner.width, height: bounds.height), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
            }
            func line(_ a: CGPoint, _ b: CGPoint) {
                UIColor(red: 0.45, green: 0.55, blue: 0.65, alpha: 1).setStroke()
                let path = UIBezierPath(); path.lineWidth = 3; path.move(to: a)
                path.addCurve(to: b, controlPoint1: CGPoint(x: (a.x+b.x)/2, y: a.y), controlPoint2: CGPoint(x: (a.x+b.x)/2, y: b.y)); path.stroke()
            }
            let root = CGRect(x: 20, y: Double(height)/2 - 130, width: 240, height: 260)
            for (index, branch) in digest.mindMap.enumerated() {
                let center = 160.0 + Double(index) * 240
                let branchRect = CGRect(x: 330, y: center - 52, width: 300, height: 104)
                line(CGPoint(x: root.maxX, y: root.midY), CGPoint(x: branchRect.minX, y: center))
                for (pointIndex, point) in branch.points.enumerated() {
                    let y = center - Double(branch.points.count - 1) * 38 + Double(pointIndex) * 76
                    let leaf = CGRect(x: 710, y: y - 34, width: 665, height: 68)
                    line(CGPoint(x: branchRect.maxX, y: center), CGPoint(x: leaf.minX, y: y)); node(leaf, point, major: false)
                }
                node(branchRect, branch.title, major: true)
            }
            node(root, digest.title, major: true)
        }
        return (png, Double(width), Double(height))
        #endif
    }
}

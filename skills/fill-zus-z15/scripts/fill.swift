import AppKit
import CoreText
import CryptoKit
import Darwin
import PDFKit

struct FormError: Error {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}

struct Options {
    var child = ""
    var data = "private-data.json"
    var template = "Z-15_pobierz i wydrukuj.pdf"
    var output: String?
    var ledger = "output/filled-certificates.json"
    var refill = false

    init(_ arguments: [String]) throws {
        var arguments = arguments.makeIterator()
        while let flag = arguments.next() {
            if flag == "--refill" {
                refill = true
                continue
            }
            guard let path = arguments.next(), !path.hasPrefix("--") else {
                throw FormError("Supply a file path for each option.")
            }
            switch flag {
            case "--child": child = path
            case "--data": data = path
            case "--template": template = path
            case "--output": output = path
            case "--ledger": ledger = path
            default: throw FormError("Use --child CHILD and optionally --data, --template, --output, --ledger, or --refill.")
            }
        }
        guard !child.isEmpty else { throw FormError("Select a child with --child CHILD.") }
    }

    func datedOutputURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        formatter.dateFormat = "yyyy-MM-dd"
        let suffix = "-\(formatter.string(from: Date()))"

        let childFilename = child.replacingOccurrences(of: #"[^\p{L}\p{N}_-]+"#,
                                                       with: "-", options: .regularExpression)
        let base = URL(fileURLWithPath: output ?? "output/Z-15-\(childFilename).pdf")
        let stem = base.pathExtension.lowercased() == "pdf"
            ? base.deletingPathExtension().lastPathComponent
            : base.lastPathComponent
        let filename = stem.hasSuffix(suffix) ? "\(stem).pdf" : "\(stem)\(suffix).pdf"
        return base.deletingLastPathComponent().appendingPathComponent(filename)
    }
}

struct TextField {
    let key: String
    let top: CGFloat
    var left: CGFloat = 238.9
    var width: CGFloat = 313.6
}

// Coordinates are PDF points from the top-left corner of the first page.
let textFields = [
    TextField(key: "identity_document", top: 506.9),
    TextField(key: "first_name", top: 542.6),
    TextField(key: "last_name", top: 569.4),
    TextField(key: "street", top: 596.2),
    TextField(key: "house_number", top: 623.0, width: 71.5),
    TextField(key: "apartment_number", top: 623.0, left: 399.7, width: 71.5),
    TextField(key: "postal_code", top: 649.8, width: 71.5),
    TextField(key: "city", top: 676.6),
    TextField(key: "country", top: 703.4),
    TextField(key: "phone", top: 739.1)
]

struct FormData: Decodable {
    let applicant: [String: String]
    let payer: Payer?
    let bankAccount: String?
    let declarations: Declarations?
    let children: [String: Child]
    let otherParent: Person?
    let date: String?
    let claim: Claim?
}

struct Payer: Decodable {
    let nip: String?
    let name: String?
}

struct Person: Decodable {
    let pesel: String?
    let firstName: String?
    let lastName: String?
}

struct Child: Decodable {
    let pesel: String?
    let firstName: String?
    let lastName: String?
    let relationship: String?
    let disabilityCertificate: Bool?
    let otherParent: Person?
}

struct Declarations: Decodable {
    enum PreviousPayer: String, Decodable {
        case yes, no, unchanged
    }

    let householdMemberCanProvideCare: Bool?
    let householdMemberCareDates: String?
    let livesWithCareRecipient: Bool?
    let previousPayerAllowance: PreviousPayer?
    let previousPayerDays: AllowanceDays?
    let previousPayerExpires: String?

    // The previous-payer answer describes one calendar year: the year it expires in.
    func previousPayerApplies(to dates: [String]) throws -> Bool {
        let expiry = try formDate(previousPayerExpires, field: "declarations.previous_payer_expires")
        guard !expiry.isEmpty else { return true }
        let end = calendarDate(expiry)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let checked = dates.isEmpty ? [Date()] : dates.compactMap(calendarDate)
        return checked.allSatisfy {
            $0 <= end && calendar.component(.year, from: $0) == calendar.component(.year, from: end)
        }
    }
}

struct Claim: Decodable {
    let periods: [ClaimPeriod]?
    let otherParentAllowance: Allowance?
}

struct ClaimPeriod: Decodable {
    let from: String
    let to: String?
    let certificateNumber: String?

    func formatted() throws -> String {
        let start = try formDate(from, field: "claim.periods.from")
        guard !start.isEmpty else { throw FormError("Each claim period needs a start date.") }
        let end = try formDate(to, field: "claim.periods.to")
        if !end.isEmpty && calendarDate(end)! < calendarDate(start)! {
            throw FormError("A claim period ends before its start date.")
        }
        let certificate = try cleanText(certificateNumber)
        let dates = end.isEmpty || end == start ? start : "\(start) – \(end)"
        return certificate.isEmpty ? dates : "\(dates), ZWOLNIENIE: \(certificate)"
    }
}

struct Allowance: Decodable {
    let received: Bool?
    let days: AllowanceDays?
}

struct AllowanceDays: Decodable {
    let childrenUnder8OrSickUnder14: Int?
    let sickChildrenOver14OrFamily: Int?
    let childrenWithDisability: Int?

    var counts: [Int?] {
        [childrenUnder8OrSickUnder14, sickChildrenOver14OrFamily, childrenWithDisability]
    }
}

func readForm(from path: String) throws -> FormData {
    do {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(FormData.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    } catch DecodingError.keyNotFound(let key, _) {
        throw FormError("Missing JSON field \(key.stringValue). See private-data.example.json.")
    } catch {
        throw FormError("Cannot read the form data. Check the JSON types in private-data.example.json.")
    }
}

func cleanText(_ value: String?) throws -> String {
    let clean = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard clean.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil else {
        throw FormError("Form values must be single-line text without control characters.")
    }
    return clean
}

func digits(_ value: String?, count: Int, field: String, formatted: Bool = false) throws -> String {
    var value = try cleanText(value)
    if formatted {
        value.removeAll { $0.isWhitespace || $0 == "-" }
        if field == "bank_account" && value.uppercased().hasPrefix("PL") {
            value.removeFirst(2)
        }
    }
    guard value.isEmpty || (value.utf8.count == count && value.utf8.allSatisfy({ (48...57).contains($0) })) else {
        throw FormError("\(field) must contain \(count) digits.")
    }
    return value
}

func peselDigits(_ value: String?, field: String) throws -> String {
    let value = try digits(value, count: 11, field: field)
    guard !value.isEmpty else { return value }
    let weights = [1, 3, 7, 9, 1, 3, 7, 9, 1, 3]
    let digits = value.utf8.map { Int($0) - 48 }
    let sum = zip(digits, weights).reduce(0) { $0 + $1.0 * $1.1 }
    if (10 - sum % 10) % 10 != digits[10] {
        fputs("Warning: \(field) failed its checksum. Verify it before filing.\n", stderr)
    }
    return value
}

func calendarDate(_ value: String) -> Date? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let parts = value.split(separator: ".").compactMap { Int($0) }
    guard parts.count == 3 && parts[2] > 0,
          let date = calendar.date(from: DateComponents(year: parts[2], month: parts[1], day: parts[0]))
    else { return nil }
    let roundTrip = calendar.dateComponents([.day, .month, .year], from: date)
    return [roundTrip.day, roundTrip.month, roundTrip.year] == parts.map(Optional.some) ? date : nil
}

func formDate(_ value: String?, field: String) throws -> String {
    let value = try cleanText(value)
    guard value.isEmpty || (value.range(of: #"\A[0-9]{2}\.[0-9]{2}\.[0-9]{4}\z"#,
                                       options: .regularExpression) != nil && calendarDate(value) != nil)
    else { throw FormError("\(field) must be a calendar date in DD.MM.YYYY format.") }
    return value
}

func textWidth(_ text: String, size: Int) -> Double {
    let font = NSFont(name: "Helvetica", size: CGFloat(size))!
    let line = CTLineCreateWithAttributedString(NSAttributedString(
        string: text, attributes: [.font: font]
    ))
    return CTLineGetTypographicBounds(line, nil, nil, nil)
}

func addText(_ text: String, to box: CGRect, alignment: NSTextAlignment, on page: PDFPage,
             maxFontSize: Int) throws {
    let bounds = box.insetBy(dx: 1, dy: 0.5)
    for size in stride(from: maxFontSize, through: 7, by: -1) {
        guard textWidth(text, size: size) <= bounds.width - 6 else { continue }
        let font = NSFont(name: "Helvetica", size: CGFloat(size))!

        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = font
        annotation.fontColor = .black
        annotation.color = .clear
        annotation.alignment = alignment
        annotation.shouldPrint = true
        annotation.userName = ""
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        page.addAnnotation(annotation)
        return
    }
    throw FormError("A value is too wide for its field.")
}

struct PageWriter {
    let page: PDFPage
    let boxSize: CGFloat = 17.86

    func text(_ value: String?, top: CGFloat, left: CGFloat = 238.9, width: CGFloat = 313.6,
              height: CGFloat = 17.86, centered: Bool = false, fontSize: Int = 11) throws {
        let value = try cleanText(value)
        guard !value.isEmpty else { return }
        let box = CGRect(x: left, y: page.bounds(for: .mediaBox).maxY - top - height,
                         width: width, height: height)
        try addText(value.uppercased(), to: box, alignment: centered ? .center : .left,
                    on: page, maxFontSize: fontSize)
    }

    func grid(_ value: String, top: CGFloat, left: CGFloat = 238.9) throws {
        for (index, character) in value.enumerated() {
            try text(String(character), top: top, left: left + CGFloat(index) * boxSize,
                     width: boxSize, centered: true)
        }
    }

    func date(_ value: String?, top: CGFloat, left: CGFloat = 238.9, field: String) throws {
        try grid(formDate(value, field: field).replacingOccurrences(of: ".", with: ""), top: top, left: left)
    }

    func mark(_ left: CGFloat, _ top: CGFloat) throws {
        try text("X", top: top, left: left, width: boxSize, centered: true)
    }

    func choice(_ value: Bool?, top: CGFloat, yes: CGFloat = 435.5, no: CGFloat = 507.0) throws {
        if let value {
            try mark(value ? yes : no, top)
        }
    }

    func twoLines(_ input: String, top: CGFloat, left: CGFloat, width: CGFloat) throws {
        guard let (lines, size) = try twoLineLayout(input, width: width) else {
            throw FormError("The dates and certificate numbers do not fit in the form's two-line field.")
        }
        for (index, line) in lines.enumerated() {
            let rowTop = top + (lines.count == 1 ? 6 : 0) + CGFloat(index) * 14
            try text(line, top: rowTop, left: left, width: width, height: 15, fontSize: size)
        }
    }
}

let periodsWidth: CGFloat = 509.9

func twoLineLayout(_ input: String, width: CGFloat) throws -> (lines: [String], size: Int)? {
    let words = try cleanText(input).uppercased().split(whereSeparator: \.isWhitespace)
    for size in stride(from: 11, through: 7, by: -1) {
        var lines: [String] = []
        var line = ""
        for word in words {
            let next = line.isEmpty ? String(word) : "\(line) \(word)"
            if textWidth(next, size: size) > width - 8 && !line.isEmpty {
                lines.append(line)
                line = String(word)
            } else {
                line = next
            }
        }
        if !line.isEmpty { lines.append(line) }
        if lines.count <= 2, lines.allSatisfy({ textWidth($0, size: size) <= width - 8 }) {
            return (lines, size)
        }
    }
    return nil
}

struct DaysRow {
    let checkTop: CGFloat
    let countLeft: CGFloat
    let countTop: CGFloat
}

func fillDays(_ days: AllowanceDays?, whenYes: Bool, on writer: PageWriter, checkboxLeft: CGFloat,
              rows: [DaysRow]) throws {
    guard let days else { return }
    guard days.counts.allSatisfy({ ($0 ?? 0) >= 0 }) else {
        throw FormError("Allowance day counts must be nonnegative whole numbers.")
    }
    guard whenYes || !days.counts.contains(where: { ($0 ?? 0) > 0 }) else {
        throw FormError("Set the matching allowance answer to yes before entering a day count.")
    }
    guard whenYes else { return }
    for (value, row) in zip(days.counts, rows) {
        guard let count = value else { continue }
        // An explicit zero is written in the box without marking the category.
        if count > 0 { try writer.mark(checkboxLeft, row.checkTop) }
        try writer.text(String(count), top: row.countTop, left: row.countLeft, width: 53.5, centered: true)
    }
}

func fillApplicant(_ values: [String: String], on writer: PageWriter) throws {
    guard Set(values.keys).isSubset(of: Set(textFields.map(\.key) + ["pesel", "birth_date"])) else {
        throw FormError("The applicant object has an unknown field. See private-data.example.json.")
    }
    let pesel = try peselDigits(values["pesel"], field: "applicant.pesel")
    let birthDate = try cleanText(values["birth_date"])
    let document = try cleanText(values["identity_document"])
    guard pesel.isEmpty || (birthDate.isEmpty && document.isEmpty) else {
        throw FormError("Enter applicant birth_date and identity_document only when PESEL is absent.")
    }
    try writer.grid(pesel, top: 432.5)
    try writer.date(birthDate, top: 459.3, field: "applicant.birth_date")
    for field in textFields {
        try writer.text(values[field.key], top: field.top, left: field.left, width: field.width)
    }
}

func fillCareDetails(_ form: FormData, child: Child, periods: String, on writer: PageWriter) throws {
    try writer.grid(digits(form.payer?.nip, count: 10, field: "payer.nip", formatted: true), top: 114.1)
    try writer.text(form.payer?.name, top: 248.0)
    try writer.grid(digits(form.bankAccount, count: 26, field: "bank_account", formatted: true),
                    top: 326.3, left: 42.7)
    try writer.twoLines(periods, top: 421.2, left: 42.7, width: periodsWidth)

    try writer.grid(peselDigits(child.pesel, field: "child.pesel"), top: 528.3)
    try writer.text(child.firstName, top: 590.8)
    try writer.text(child.lastName, top: 617.6)
    try writer.text(child.relationship, top: 689.0)
    try writer.choice(child.disabilityCertificate, top: 742.9)
}

func fillDeclarations(_ form: FormData, child: Child, dates: [String],
                      on writer: PageWriter) throws {
    let declarations = form.declarations
    try writer.choice(declarations?.householdMemberCanProvideCare, top: 118.8)
    let careDates = try cleanText(declarations?.householdMemberCareDates)
    if !careDates.isEmpty {
        guard declarations?.householdMemberCanProvideCare == true else {
            throw FormError("Set household_member_can_provide_care to true before providing care dates.")
        }
        try writer.twoLines(careDates, top: 145.6, left: 60.3, width: 492.2)
    }
    try writer.choice(declarations?.livesWithCareRecipient, top: 193.8)
    let current = try declarations?.previousPayerApplies(to: dates) ?? true
    if !current {
        fputs("Warning: the previous-payer answer has expired for this application and is left blank.\n", stderr)
    }
    let previous = current ? declarations?.previousPayerAllowance : nil
    if previous == .unchanged {
        try writer.mark(435.5, 247.4)
    } else {
        try writer.choice(previous.map { $0 == .yes }, top: 220.6)
    }
    try fillDays(current ? declarations?.previousPayerDays : nil, whenYes: previous == .yes, on: writer,
                 checkboxLeft: 60.3, rows: [
        DaysRow(checkTop: 291.6, countLeft: 184.8, countTop: 301.8),
        DaysRow(checkTop: 326.5, countLeft: 430.4, countTop: 326.8),
        DaysRow(checkTop: 352.9, countLeft: 105.1, countTop: 375.0)
    ])

    let parent = child.otherParent ?? form.otherParent
    try writer.grid(peselDigits(parent?.pesel, field: "other_parent.pesel"), top: 477.5)
    try writer.text(parent?.firstName, top: 584.8)
    try writer.text(parent?.lastName, top: 611.6)
    let allowance = form.claim?.otherParentAllowance
    try writer.choice(allowance?.received, top: 638.8, yes: 328.3, no: 381.9)
    try fillDays(allowance?.days, whenYes: allowance?.received == true, on: writer,
                 checkboxLeft: 42.7, rows: [
        DaysRow(checkTop: 683.1, countLeft: 167.2, countTop: 693.1),
        DaysRow(checkTop: 718.0, countLeft: 412.8, countTop: 718.3),
        DaysRow(checkTop: 744.4, countLeft: 87.5, countTop: 766.5)
    ])
}

// Some PDFKit releases omit /Length on the TrueType streams in annotation
// appearances. Correct those objects in a PDF incremental update.
func repairAppearanceFonts(in pdf: Data) throws -> Data {
    // Decode one code unit per byte so regex ranges are also byte ranges.
    let byteString = String(decoding: pdf.map { UInt16($0) }, as: UTF16.self)
    let source = byteString as NSString
    let range = NSRange(location: 0, length: source.length)
    let fontHeader = try NSRegularExpression(
        pattern: #"(?m)^([0-9]+) 0 obj\s*<< /Length1 ([0-9]+) >>\s*stream\r?\n"#
    )
    let fonts = fontHeader.matches(in: byteString, range: range)
    guard !fonts.isEmpty else { return pdf }

    let trailer = try NSRegularExpression(
        pattern: #"(?s)\btrailer\s*<<(.*?)>>\s*startxref\s*([0-9]+)\s*%%EOF\s*\z"#
    )
    guard let end = trailer.firstMatch(in: byteString, range: range) else {
        throw FormError("Cannot locate the output PDF cross-reference table.")
    }

    var output = pdf
    var entries: [(object: Int, offset: Int)] = []
    for font in fonts {
        let object = Int(source.substring(with: font.range(at: 1)))!
        let length = Int(source.substring(with: font.range(at: 2)))!
        let start = NSMaxRange(font.range)
        guard start + length < source.length,
              source.substring(from: start + length).hasPrefix("\nendstream") else {
            throw FormError("Cannot verify an embedded PDF font stream.")
        }
        entries.append((object, output.count))
        output.append(Data("\(object) 0 obj\n<< /Length1 \(length) /Length \(length) >>\nstream\n".utf8))
        output.append(pdf[start..<(start + length)])
        output.append(Data("\nendstream\nendobj\n".utf8))
    }
    let offset = output.count
    output.append(Data("xref\n".utf8))
    for entry in entries.sorted(by: { $0.object < $1.object }) {
        output.append(Data("\(entry.object) 1\n".utf8))
        output.append(Data(String(format: "%010d 00000 n \n", entry.offset).utf8))
    }
    let previous = source.substring(with: end.range(at: 2))
    let dictionary = source.substring(with: end.range(at: 1))
    output.append(Data("trailer\n<<\(dictionary) /Prev \(previous) >>\nstartxref\n\(offset)\n%%EOF\n".utf8))
    return output
}

// Certificate number -> name of the PDF that already contains it.
func readLedger(from url: URL) throws -> [String: String] {
    guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
    guard let data = try? Data(contentsOf: url),
          let ledger = try? JSONDecoder().decode([String: String].self, from: data) else {
        throw FormError("Cannot read the certificate ledger. Fix or move it before generating.")
    }
    return ledger
}

func certificateKey(_ period: ClaimPeriod) throws -> String {
    try cleanText(period.certificateNumber).uppercased().filter { !$0.isWhitespace }
}

func fill(_ options: Options) throws {
    let datedOutput = options.datedOutputURL()
    let templateURL = URL(fileURLWithPath: options.template)
    guard let templateData = try? Data(contentsOf: templateURL) else {
        throw FormError("Cannot read the Z-15 template.")
    }
    // Refuse revisions whose field coordinates have not been verified.
    let digest = SHA256.hash(data: templateData).map { String(format: "%02x", $0) }.joined()
    guard digest == "10562d0a195960feb540614ca1beb27dd58ee5736a018b3edb8c82bbfbe7b855",
          PDFDocument(data: templateData)?.pageCount == 9 else {
        throw FormError("The template differs from the supported printable Z-15 PDF.")
    }
    let form = try readForm(from: options.data)
    guard let child = form.children[options.child] else {
        let keys = form.children.keys.sorted().joined(separator: ", ")
        if keys.isEmpty {
            throw FormError("The data file contains no child profiles. Add a profile under children.")
        }
        throw FormError("Unknown child profile. Available keys for --child: \(keys).")
    }
    let ledgerURL = URL(fileURLWithPath: options.ledger)
    var ledger = try readLedger(from: ledgerURL)
    let periods = form.claim?.periods ?? []
    var seen = Set<String>()
    let pending = try periods.filter { period in
        let key = try certificateKey(period)
        guard !key.isEmpty else { return true }
        return seen.insert(key).inserted && (options.refill || ledger[key] == nil)
    }
    if pending.isEmpty && !periods.isEmpty {
        print("Nothing new to fill. Every certificate is already in the ledger. Use --refill to repeat.")
        return
    }

    // One application holds as many periods as fit in its two-line field.
    var groups: [(text: String, keys: [String], dates: [String])] = []
    for period in pending {
        let text = try period.formatted()
        let key = try certificateKey(period)
        let dates = [period.from, period.to ?? ""].map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if let last = groups.last,
           try twoLineLayout("\(last.text); \(text)", width: periodsWidth) != nil {
            groups[groups.count - 1] = ("\(last.text); \(text)", last.keys + [key], last.dates + dates)
        } else {
            groups.append((text, [key], dates))
        }
    }
    if groups.isEmpty { groups = [("", [], [])] }

    for group in groups {
        let name = try save(form, child: child, periods: group.text, dates: group.dates,
                            templateData: templateData, to: datedOutput)
        let keys = group.keys.filter { !$0.isEmpty }
        guard !keys.isEmpty else { continue }
        for key in keys { ledger[key] = name }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: ledgerURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try encoder.encode(ledger).write(to: ledgerURL, options: .atomic)
    }
}

func save(_ form: FormData, child: Child, periods: String, dates: [String], templateData: Data,
          to datedOutput: URL) throws -> String {
    guard let document = PDFDocument(data: templateData),
          let firstPage = document.page(at: 0), let secondPage = document.page(at: 1),
          let thirdPage = document.page(at: 2), let fifthPage = document.page(at: 4) else {
        throw FormError("Cannot open the Z-15 template.")
    }
    try fillApplicant(form.applicant, on: PageWriter(page: firstPage))
    try fillCareDetails(form, child: child, periods: periods, on: PageWriter(page: secondPage))
    try fillDeclarations(form, child: child, dates: dates, on: PageWriter(page: thirdPage))
    try PageWriter(page: fifthPage).date(form.date, top: 678.7, left: 78.3, field: "date")
    guard let pdfData = document.dataRepresentation() else {
        throw FormError("Cannot create the output PDF.")
    }

    let folder = datedOutput.deletingLastPathComponent()
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    let temporary = folder.appendingPathComponent(".\(UUID().uuidString).pdf")
    defer { try? fileManager.removeItem(at: temporary) }
    try repairAppearanceFonts(in: pdfData).write(to: temporary, options: .withoutOverwriting)
    let stem = datedOutput.deletingPathExtension().lastPathComponent
    var output = datedOutput
    var copyNumber = 2
    // Publish the completed PDF atomically and try the next name on a collision.
    while Darwin.link(temporary.path, output.path) != 0 {
        guard errno == EEXIST else {
            throw FormError("Cannot save the output PDF. Check the destination path and permissions.")
        }
        output = folder.appendingPathComponent("\(stem)-\(copyNumber).pdf")
        copyNumber += 1
    }
    print("Filled Z-15 PDF saved as \(output.lastPathComponent).")
    return output.lastPathComponent
}

umask(0o077)
do {
    try fill(Options(Array(CommandLine.arguments.dropFirst())))
} catch let error as FormError {
    fputs("Error: \(error.message)\n", stderr)
    exit(EXIT_FAILURE)
} catch {
    fputs("Error: Cannot write the output PDF. Check the destination path and permissions.\n", stderr)
    exit(EXIT_FAILURE)
}

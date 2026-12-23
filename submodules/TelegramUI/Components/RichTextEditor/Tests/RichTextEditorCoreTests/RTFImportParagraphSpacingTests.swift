import XCTest
@testable import RichTextEditorCore

/// `RTFImport.document(fromRTF:paragraphSpacing:)`: a paragraph gap that only exists as spacing (`\saN` / `\sbN`) —
/// how WebKit writes the margins of a copied web page, a ChatGPT or Claude reply among them — becomes an empty
/// paragraph, a blank line (#70). Items of one list stay on consecutive lines.
final class RTFImportParagraphSpacingTests: XCTestCase {
    private func lines(_ rtf: String, spacing: RTFImport.ParagraphSpacing = .blankLines) -> [String] {
        let document = RTFImport.document(fromRTF: Data(rtf.utf8), paragraphSpacing: spacing)
        return (document?.blocks ?? []).compactMap { block -> String? in
            guard case .paragraph(let paragraph) = block else { return nil }
            let text = paragraph.runs.map(\.text).joined()
            return paragraph.list == nil ? text : "• " + text
        }
    }

    /// What iOS Safari puts on the pasteboard (`public.rtf`) for a ChatGPT-shaped page: `<h3>`, `<p>`, `<ul>`/`<ol>`
    /// of `<li><p>`, and a `<p>` of `<b>Key:</b> value<br>` lines (captured from the iPhone 18 Pro simulator).
    private let webKitReply = """
    {\\rtf1\\ansi\\ansicpg1252\\cocoartf2907
    \\cocoatextscaling1\\cocoaplatform1{\\fonttbl\\f0\\fnil\\fcharset0 .SFUI-Bold;\\f1\\fnil\\fcharset0 .SFUI-Regular;}
    {\\colortbl;\\red255\\green255\\blue255;\\red0\\green0\\blue0;}
    {\\*\\listtable{\\list\\listtemplateid1\\listhybrid{\\listlevel\\levelnfc23\\levelnfcn23\\leveljc0\\leveljcn0\\levelfollow0\\levelstartat0\\levelspace360\\levelindent0{\\*\\levelmarker \\{disc\\}}{\\leveltext\\leveltemplateid1\\'01\\uc0\\u8226 ;}{\\levelnumbers;}\\fi-360\\li720\\lin720 }{\\listname ;}\\listid1}}
    \\deftab720
    \\pard\\pardeftab720\\sa280\\partightenfactor0

    \\f0\\b\\fs42 \\cf0 Silver Service Training & Experience\\
    \\pard\\pardeftab720\\sa300\\partightenfactor0

    \\f1\\b0\\fs46 \\cf0 Candidates should have formal 
    \\f0\\b Silver Service
    \\f1\\b0  training.\\
    They should have a good understanding of:\\
    \\pard\\tx220\\tx720\\pardeftab720\\li720\\fi-720\\sa300\\partightenfactor0
    \\ls1\\ilvl0\\cf0 {\\listtext\t\\uc0\\u8226 \t}Formal table setting and dining etiquette.
    \\fs30 \\
    \\ls1\\ilvl0
    \\fs46 {\\listtext\t\\uc0\\u8226 \t}Silver Service techniques.
    \\fs30 \\
    \\pard\\pardeftab720\\sa280\\partightenfactor0

    \\f0\\b\\fs42 \\cf0 Position Summary\\
    \\pard\\pardeftab720\\sa300\\partightenfactor0

    \\fs46 \\cf0 Position:
    \\f1\\b0  Private Household Butler
    \\fs30 \\uc0\\u8232 
    \\f0\\b\\fs46 Employment:
    \\f1\\b0  Full-time\\
    We are looking for a candidate.\\
    }
    """

    func test_webKitReply_paragraphGapsBecomeBlankLines_listItemsStayTogether() {
        XCTAssertEqual(lines(webKitReply), [
            "Silver Service Training & Experience",
            "Candidates should have formal Silver Service training.",
            "",
            "They should have a good understanding of:",
            "",
            "• Formal table setting and dining etiquette.",
            "• Silver Service techniques.",
            "",
            "Position Summary",
            "Position: Private Household Butler\u{2028}Employment: Full-time",
            "",
            "We are looking for a candidate."
        ])
    }

    func test_withoutTheOption_importIsUnchanged() {
        XCTAssertEqual(lines(webKitReply, spacing: .ignored), [
            "Silver Service Training & Experience",
            "Candidates should have formal Silver Service training.",
            "They should have a good understanding of:",
            "• Formal table setting and dining etiquette.",
            "• Silver Service techniques.",
            "Position Summary",
            "Position: Private Household Butler\u{2028}Employment: Full-time",
            "We are looking for a candidate."
        ])
    }

    func test_smallSpacing_isNotABlankLine() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa120 a\\\nb\\\n}"), ["a", "b"])
    }

    func test_spaceBeforeTheNextParagraph_isABlankLine() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard a\\\n\\pard\\sb240 b\\\n}"), ["a", "", "b"])
    }

    /// Notes and TextEdit write a blank line as an empty paragraph; spacing on top of it adds no second one.
    func test_existingBlankLine_isNotDoubled() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa300 a\\\n\\\nb\\\n}"), ["a", "", "b"])
    }

    /// RTF that separates paragraphs with `\pard` alone (no `\par`): the gap is the spacing of the paragraph
    /// `\pard` ends, read before `\pard` resets it.
    func test_pardSeparatedParagraphs_useTheEndingParagraphsSpacing() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa300 a\\pard\\sa0 b\\pard c}"), ["a", "", "b", "c"])
    }

    func test_noTrailingBlankLine() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa300 a\\\nb\\\n}"), ["a", "", "b"])
    }

    /// A stylesheet entry's spacing is not the body's.
    func test_stylesheetSpacing_isIgnored() {
        XCTAssertEqual(lines("{\\rtf1\\ansi{\\stylesheet{\\s1\\sa400 Heading;}}a\\\nb\\\n}"), ["a", "b"])
    }

    /// A spacer paragraph (`<p>&nbsp;</p>`, `<p><br></p>`) already is the blank line: none is added beside it.
    func test_whitespaceOnlySpacer_isABlankLine() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa300 a\\\n\\uc0\\u160 \\\nb\\\n}"), ["a", "\u{00A0}", "b"])
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa300 a\\\n\\uc0\\u8232 \\\nb\\\n}"), ["a", "\u{2028}", "b"])
    }

    /// WebKit keeps a `<li>`'s own margins but drops the list's: the paragraph after a list of plain `<li>`s has no
    /// space before it, only its own space after. Leaving a list into a paragraph that is spaced like that is a gap.
    func test_paragraphAfterAListOfPlainItems_isSetApart() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa300 \\b Kit:\\b0\\\n\\pard\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Mold\\\n\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Lid\\\n\\pard\\sa300 \\b Steps:\\b0\\\n\\pard More\\\n}"), [
            "Kit:", "• Mold", "• Lid", "", "Steps:", "More"
        ])
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard Kit:\\\n\\pard\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Mold\\\n\\pard Steps:\\\n}"), [
            "Kit:", "• Mold", "Steps:"
        ])
    }

    // MARK: - A rich document (`.blankLinesBetweenBodyParagraphs`)

    private func blocks(_ rtf: String) -> [String] {
        let document = RTFImport.document(fromRTF: Data(rtf.utf8), paragraphSpacing: .blankLinesBetweenBodyParagraphs)
        return (document?.blocks ?? []).map { block -> String in
            switch block {
            case .paragraph(let paragraph):
                let text = paragraph.runs.map(\.text).joined()
                if paragraph.style != .body { return "# " + text }
                return paragraph.list == nil ? text : "• " + text
            case .code(let code):
                return "```" + code.runs.map(\.text).joined()
            default:
                return "?"
            }
        }
    }

    /// Claude's / ChatGPT's shape: a paragraph, a bold "Key:" line, its list, the next "Key:" line. Every gap between
    /// text paragraphs and lists is the blank line it reads as.
    func test_richDocument_gapsBetweenParagraphsAndListsAreBlankLines() {
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\pard\\sa300 Intro\\\n\\b Kit:\\b0\\\n\\pard\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Mold\\\n\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Lid\\\n\\pard\\sa300 \\b Steps:\\b0\\\n}"), [
            "Intro", "", "Kit:", "• Mold", "• Lid", "", "Steps:"
        ])
    }

    /// A heading or a code block is already set apart by the renderer's block spacing: a blank line beside it would
    /// double the gap.
    func test_richDocument_noBlankLineBesideAHeadingOrACodeBlock() {
        let rtf = "{\\rtf1\\ansi{\\fonttbl\\f0\\fswiss Helvetica;\\f1\\fmodern Courier;}\\pard\\sa300\\f0\\fs24 Body text\\\n\\fs40 Title\\\n\\fs24 More body\\\n\\f1 code\\\n\\f0 Last line\\\n}"
        XCTAssertEqual(blocks(rtf), ["Body text", "# Title", "More body", "```code", "Last line"])
        XCTAssertEqual(lines(rtf), ["Body text", "", "Title", "More body", "", "", "Last line"])
    }

    /// The captured Safari copy writes its body at 23pt (`\fs46`) and its `<h3>` at 21pt: sizes that read as headings
    /// against RTF's 12pt default, but not against the page's own body. Nothing is a heading, and every gap between
    /// text paragraphs is a blank line, as in the legacy composer's paste, except under a bold `<h3>` or label.
    func test_richDocument_safariReply_bodyIsNotAHeading_gapsAreBlankLines() {
        XCTAssertEqual(blocks(webKitReply), [
            "Silver Service Training & Experience",
            "Candidates should have formal Silver Service training.",
            "",
            "They should have a good understanding of:",
            "",
            "• Formal table setting and dining etiquette.",
            "• Silver Service techniques.",
            "",
            "Position Summary",
            "Position: Private Household Butler\u{2028}Employment: Full-time",
            "",
            "We are looking for a candidate."
        ])
    }

    /// In iOS-scaled text (`\cocoatextscaling1`) a paragraph larger than the body is still a heading; so is a lone large
    /// paragraph. Unscaled RTF keeps the absolute reading.
    func test_headingsAreReadAgainstTheBodySize() {
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\cocoatextscaling1\\pard\\sa300\\fs46 Body text that is long\\\n\\fs56 Title\\\n\\fs46 More body text here\\\n}"), [
            "Body text that is long", "# Title", "More body text here"
        ])
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\cocoatextscaling1\\pard\\fs48 Title\\\n}"), ["# Title"])
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\pard\\fs46 Body text that is long\\\n\\fs46 More body text here\\\n}"), [
            "# Body text that is long", "# More body text here"
        ])
    }

    /// One section of a Safari reply: its `<h3>` (21pt) over one paragraph (23pt). A heading smaller than the text
    /// under it only happens on a scaled-up page: both are body text, the paragraph right under its heading.
    func test_richDocument_safariSectionOfOneParagraph_bodyIsNotAHeading() {
        let rtf = "{\\rtf1\\ansi\\cocoatextscaling1\\cocoaplatform1\\pard\\pardeftab720\\sa280\\f0\\b\\fs42 Silver Service Training\\\n\\pard\\pardeftab720\\sa300\\f1\\b0\\fs46 Candidates should have formal Silver Service training.\\\n}"
        XCTAssertEqual(blocks(rtf), ["Silver Service Training", "Candidates should have formal Silver Service training."])
    }

    /// Mostly a list: WebKit ends each `<li>` at 15pt (`\fs30 \`), though its text is at the 23pt body size. The body
    /// size is read from the text, so the paragraphs around the list are body text and the gaps stay.
    func test_richDocument_safariReplyThatIsMostlyAList_bodyIsNotAHeading() {
        let rtf = """
        {\\rtf1\\ansi\\cocoatextscaling1\\cocoaplatform1{\\fonttbl\\f0\\fnil .SFUI-Bold;\\f1\\fnil .SFUI-Regular;}
        \\pard\\pardeftab720\\sa300\\f1\\fs46 They should know:\\
        \\pard\\tx220\\tx720\\pardeftab720\\li720\\fi-720\\sa300
        \\ls1\\ilvl0 {\\listtext\t\\uc0\\u8226 \t}Formal table setting and dining etiquette for every course.
        \\fs30 \\
        \\ls1\\ilvl0\\fs46 {\\listtext\t\\uc0\\u8226 \t}Silver Service techniques at a formal dinner party.
        \\fs30 \\
        \\ls1\\ilvl0\\fs46 {\\listtext\t\\uc0\\u8226 \t}Handling and care of silverware, china, crystal.
        \\fs30 \\
        \\pard\\pardeftab720\\sa300\\f0\\b\\fs46 Instruction:\\
        \\f1\\b0 We are looking for a candidate.\\
        }
        """
        XCTAssertEqual(blocks(rtf), [
            "They should know:",
            "",
            "• Formal table setting and dining etiquette for every course.",
            "• Silver Service techniques at a formal dinner party.",
            "• Handling and care of silverware, china, crystal.",
            "",
            "Instruction:",
            "We are looking for a candidate."
        ])
    }

    /// A copy that is mostly headings keeps them, scaled or not: the body size must hold most of the text in two
    /// paragraphs or more, or sit under a smaller heading. The editor's own export (unscaled) keeps its headings.
    func test_headingDominatedCopies_keepTheirHeadings() {
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\cocoatextscaling1\\pard\\fs48 A fairly long article title here\\\n\\fs34 Intro\\\n}"), ["# A fairly long article title here", "Intro"])
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\pard\\fs42 Getting started\\\n\\fs38 Installation\\\n}"), ["# Getting started", "# Installation"])
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\cocoatextscaling1\\pard\\fs48 Title\\\n\\fs42 Section\\\n\\fs34 Body\\\n}"), ["# Title", "# Section", "Body"])
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\cocoatextscaling1\\pard\\sa300\\fs48 Why it works\\\n\\fs32 It does.\\\n}"), ["# Why it works", "It does."])
        // A title and a heading over a short line, the title the longest text (a Notes- or Pages-shaped copy).
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\cocoatextscaling1\\pard\\fs56 Weekend trip planning notes\\\n\\fs44 Things to pack\\\n\\fs34 Socks\\\n}"), ["# Weekend trip planning notes", "# Things to pack", "Socks"])
        // Two headings of one size over short lines: text below 18pt means the page is not scaled up.
        XCTAssertEqual(blocks("{\\rtf1\\ansi\\cocoatextscaling1\\pard\\fs56 Trip\\\n\\fs44 Things to pack for the weekend\\\n\\fs34 Socks\\\n\\fs44 Things to buy before we leave\\\n\\fs34 Milk\\\n}"), [
            "# Trip", "# Things to pack for the weekend", "Socks", "# Things to buy before we leave", "Milk"
        ])
    }

    /// Scaled text with a 20pt body: the 18pt list items under it are body text, not headings.
    func test_scaledCopy_listItemsSmallerThanTheBody_areBodyText() {
        let rtf = "{\\rtf1\\ansi\\cocoatextscaling1\\pard\\sa300\\fs40 They should know the following:\\\n\\pard\\ls1\\ilvl0\\fs36 {\\listtext\t\\u8226 \t}Table setting\\\n\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Silver service\\\n}"
        XCTAssertEqual(blocks(rtf), ["They should know the following:", "", "• Table setting", "• Silver service"])
    }

    /// Dmitry's Claude reply as a web page writes it (2569 / 2570): each bold "Key:" label has the page's paragraph
    /// spacing after it, a plain `<li>` list has none. The list starts right under its label, as in WhatsApp; the gap
    /// between the first list and the next label stays (#70, MR !136 review).
    private let dmitrysReply = """
        {\\rtf1\\ansi\\ansicpg1252\\cocoartf2907
        {\\fonttbl\\f0\\fnil\\fcharset0 HelveticaNeue-Bold;\\f1\\fnil\\fcharset0 HelveticaNeue;}
        \\pard\\pardeftab720\\sa320\\partightenfactor0
        \\f0\\b\\fs32 \\uc0\\u1050 \\uc0\\u1086 \\uc0\\u1084 \\uc0\\u1087 \\uc0\\u1083 \\uc0\\u1077 \\uc0\\u1082 \\uc0\\u1090 \\uc0\\u1072 \\uc0\\u1094 \\uc0\\u1080 \\uc0\\u1103 :
        \\f1\\b0 \\
        \\pard\\tx220\\tx720\\pardeftab720\\li720\\fi-720\\partightenfactor0
        \\ls1\\ilvl0 {\\listtext\t\\uc0\\u8226 \t}\\uc0\\u1060 \\uc0\\u1086 \\uc0\\u1088 \\uc0\\u1084 \\uc0\\u1072  \\uc0\\u1076 \\uc0\\u1083 \\uc0\\u1103  \\uc0\\u1083 \\uc0\\u1100 \\uc0\\u1076 \\uc0\\u1072 \\
        \\ls1\\ilvl0 {\\listtext\t\\uc0\\u8226 \t}\\uc0\\u1050 \\uc0\\u1088 \\uc0\\u1099 \\uc0\\u1096 \\uc0\\u1082 \\uc0\\u1072  \\uc0\\u1076 \\uc0\\u1083 \\uc0\\u1103  \\uc0\\u1092 \\uc0\\u1086 \\uc0\\u1088 \\uc0\\u1084 \\uc0\\u1099 \\
        \\ls1\\ilvl0 {\\listtext\t\\uc0\\u8226 \t}\\uc0\\u1055 \\uc0\\u1086 \\uc0\\u1076 \\uc0\\u1089 \\uc0\\u1090 \\uc0\\u1072 \\uc0\\u1074 \\uc0\\u1082 \\uc0\\u1072  \\uc0\\u1080 \\uc0\\u1079  \\uc0\\u1085 \\uc0\\u1077 \\uc0\\u1088 \\uc0\\u1078 \\uc0\\u1072 \\uc0\\u1074 \\uc0\\u1077 \\uc0\\u1102 \\uc0\\u1097 \\uc0\\u1077 \\uc0\\u1081  \\uc0\\u1089 \\uc0\\u1090 \\uc0\\u1072 \\uc0\\u1083 \\uc0\\u1080  (\\uc0\\u1089 \\uc0\\u1086 \\uc0\\u1073 \\uc0\\u1080 \\uc0\\u1088 \\uc0\\u1072 \\uc0\\u1077 \\uc0\\u1090  \\uc0\\u1090 \\uc0\\u1072 \\uc0\\u1083 \\uc0\\u1091 \\uc0\\u1102  \\uc0\\u1074 \\uc0\\u1086 \\uc0\\u1076 \\uc0\\u1091 )\\
        \\pard\\pardeftab720\\sa320\\partightenfactor0
        \\f0\\b \\uc0\\u1048 \\uc0\\u1085 \\uc0\\u1089 \\uc0\\u1090 \\uc0\\u1088 \\uc0\\u1091 \\uc0\\u1082 \\uc0\\u1094 \\uc0\\u1080 \\uc0\\u1103 :
        \\f1\\b0 \\
        \\pard\\tx220\\tx720\\pardeftab720\\li720\\fi-720\\partightenfactor0
        \\ls2\\ilvl0 {\\listtext\t1\t}\\uc0\\u1053 \\uc0\\u1072 \\uc0\\u1083 \\uc0\\u1077 \\uc0\\u1081 \\uc0\\u1090 \\uc0\\u1077  \\uc0\\u1074 \\uc0\\u1086 \\uc0\\u1076 \\uc0\\u1091  \\uc0\\u1074  \\uc0\\u1092 \\uc0\\u1086 \\uc0\\u1088 \\uc0\\u1084 \\uc0\\u1091 .\\
        \\pard\\tx940\\tx1440\\pardeftab720\\li1440\\fi-1440\\partightenfactor0
        \\ls2\\ilvl1 {\\listtext\t\\uc0\\u9702 \t}\\uc0\\u1053 \\uc0\\u1072  \\uc0\\u1101 \\uc0\\u1090 \\uc0\\u1086 \\uc0\\u1084  \\uc0\\u1101 \\uc0\\u1090 \\uc0\\u1072 \\uc0\\u1087 \\uc0\\u1077  \\uc0\\u1076 \\uc0\\u1086 \\uc0\\u1073 \\uc0\\u1072 \\uc0\\u1074 \\uc0\\u1100 \\uc0\\u1090 \\uc0\\u1077  \\uc0\\u1091 \\uc0\\u1082 \\uc0\\u1088 \\uc0\\u1072 \\uc0\\u1096 \\uc0\\u1077 \\uc0\\u1085 \\uc0\\u1080 \\uc0\\u1103 .\\
        \\pard\\tx220\\tx720\\pardeftab720\\li720\\fi-720\\partightenfactor0
        \\ls2\\ilvl0 {\\listtext\t2\t}\\uc0\\u1055 \\uc0\\u1086 \\uc0\\u1089 \\uc0\\u1090 \\uc0\\u1072 \\uc0\\u1074 \\uc0\\u1100 \\uc0\\u1090 \\uc0\\u1077  \\uc0\\u1074  \\uc0\\u1084 \\uc0\\u1086 \\uc0\\u1088 \\uc0\\u1086 \\uc0\\u1079 \\uc0\\u1080 \\uc0\\u1083 \\uc0\\u1082 \\uc0\\u1091  \\uc0\\u1085 \\uc0\\u1072  24 \\uc0\\u1095 \\uc0\\u1072 \\uc0\\u1089 \\uc0\\u1072 .\\
        }
        """

    func test_dmitrysReply_noBlankLineUnderALabel_oneBetweenBlocks() {
        XCTAssertEqual(lines(dmitrysReply), [
            "Комплектация:",
            "• Форма для льда",
            "• Крышка для формы",
            "• Подставка из нержавеющей стали (собирает талую воду)",
            "",
            "Инструкция:",
            "• Налейте воду в форму.",
            "• На этом этапе добавьте украшения.",
            "• Поставьте в морозилку на 24 часа."
        ])
        XCTAssertEqual(blocks(dmitrysReply), lines(dmitrysReply))
    }

    /// A heading followed by its paragraph: no blank line, whatever the spacing; and never two blank lines in a row
    /// nor one at either end.
    func test_headingThenParagraph_noBlankLine_blankLinesCollapse() {
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\sa300\\fs24 Body before.\\\n\\b\\fs40 Title\\\n\\b0\\fs24 Body after.\\\n}"), ["Body before.", "", "Title", "Body after."])
        XCTAssertEqual(lines("{\\rtf1\\ansi\\pard\\\n\\\none\\\n\\\n\\\n\\\ntwo\\\n\\\n\\\n}"), ["one", "", "two"])
    }

    /// A plain line that ends with ":" is not a label however short ("What you need to bring with you:", 32 characters):
    /// the gap under it is a blank line, in both modes. The same line in bold is one.
    func test_shortPlainLineEndingWithAColon_keepsTheBlankLineUnderIt() {
        let plain = "{\\rtf1\\ansi\\pard\\sa300 What you need to bring with you:\\\nPassport.\\\n}"
        let bold = "{\\rtf1\\ansi\\pard\\sa300 \\b What you need to bring with you:\\b0\\\nPassport.\\\n}"
        XCTAssertEqual(lines(plain), ["What you need to bring with you:", "", "Passport."])
        XCTAssertEqual(lines(plain, spacing: .blankLinesBetweenBodyParagraphs), ["What you need to bring with you:", "", "Passport."])
        XCTAssertEqual(lines(bold), ["What you need to bring with you:", "Passport."])
    }

    /// A bold sentence at the body size of a scaled Safari copy is body text, not a heading: the gap after it stays.
    /// The bold `<h3>`, smaller than the body there, is still a heading.
    func test_scaledCopy_boldSentenceAtTheBodySize_keepsTheGapAfterIt() {
        let rtf = "{\\rtf1\\ansi\\cocoatextscaling1\\pard\\sa300\\b\\fs42 Safety\\\n\\b0\\fs46 First paragraph of the page body.\\\n\\b Never mix bleach with ammonia, it is dangerous.\\\n\\b0 Second paragraph of the page body.\\\n}"
        XCTAssertEqual(lines(rtf), ["Safety", "First paragraph of the page body.", "", "Never mix bleach with ammonia, it is dangerous.", "", "Second paragraph of the page body."])
    }

    /// A scaled page's spacer (`<p>&nbsp;</p>` at the 23pt body size) is a blank line like any other: none under a
    /// heading, none at the end.
    func test_scaledSpacer_isABlankLine() {
        let rtf = "{\\rtf1\\ansi\\cocoatextscaling1\\pard\\b\\fs42 Safety\\\n\\b0\\fs46 \\uc0\\u160 \\\nFirst paragraph of the page body.\\\nSecond paragraph of the page body.\\\n\\uc0\\u160 \\\n}"
        XCTAssertEqual(blocks(rtf), ["Safety", "First paragraph of the page body.", "Second paragraph of the page body."])
    }
}

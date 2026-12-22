package body Pdflib.Testing.Corpus is

   function Outcomes return Outcome_List is
     [(+"book-pdflatex.pdf", 1, Incomplete_Rendering, Unsupported_Feature, Success,
       +"pdf.graphics.font_unsupported",
       +"Chapter 1|The first chapter|It was a quiet morning in the reading room.|office, flight, affine, difficult."
       & "|Numbers 0123456789, punctuation " & Character'Val (16#E2#) & Character'Val (16#80#)
       & Character'Val (16#9C#),
       +"pdfTeX embeds Computer Modern as Type 1 programs (FontFile), which pdflib does not draw: the page is"
       & " blank with Font_Unsupported; text is complete (ligatures, quotes, accents through the encoding)."),
      (+"office-calc.pdf", 1, Success, Success, Success, +"",
       +"sheet|Item|Paper|Quantity Unit price Total|10 4.50|2 79.90|50 0.80|244.80|Seite 1",
       +"LibreOffice Calc, TrueType subset: matches the independent render; table columns are read as"
       & " column blocks (documented heuristic), adjacent right-aligned cells separated by a space."),
      (+"office-writer.pdf", 1, Success, Success, Success, +"",
       +"Quarterly report|This report summarises the third quarter. Revenue grew by 12 % compared with the previous"
       & "|North 1 200 1 340|Office relocation completed.|Serif paragraph: Sincerely, the finance team.",
       +"LibreOffice Writer from HTML, TrueType subsets (sans and serif), link: matches the independent render."
       & " The source's image was linked, not embedded: no renderer draws it."),
      (+"scanned-ocr.pdf", 1, Success, Success, Success, +"",
       +"Scanned letter|Dear reader, this page was printed and scanned.|The text layer below the image comes"
       & " from OCR.|Invoice number 4711, due on 15 January 2027.",
       +"Tesseract: a grayscale JPEG page with an invisible (Tr 3) GlyphLessFont text layer, each line at"
       & " its own skew angle: image matches the independent render; OCR text read title first."),
      (+"technical-lualatex.pdf", 1, Incomplete_Rendering, Unsupported_Feature, Incomplete_Text,
       +"pdf.graphics.font_unsupported pdf.navigation.annotation_appearance_missing",
       +"Technical note: bounded rendering|Contents|1 Introduction|A renderer for untrusted documents must"
       & " bound every resource.|Parsing is linear in the input size.|2 Cost model",
       +"LuaLaTeX: body text in Latin Modern OpenType (CFF) draws; amsmath uses Computer Modern Type 1"
       & " programs, not drawn (Font_Unsupported) and without ToUnicode (Incomplete_Text); ocgx2's"
       & " 3x3 pt widget has no appearance (pdflib synthesizes none); hyperref link borders are not drawn"
       & " because the links have no appearance stream."),
      (+"technical-lualatex.pdf", 2, Incomplete_Rendering, Unsupported_Feature, Success,
       +"pdf.content.operator_context_invalid pdf.navigation.annotation_appearance_missing",
       +"3 Figure|Visible layer: this sentence belongs to an optional content group that is on.|Back to the"
       & " introduction.",
       +"TikZ shadings (axial, radial), 50 % fills, dashes and rounded joins match the independent render;"
       & " PGF's closing 'n' outside a path object is a warning (SPECIFICATION D11); the ON layer is drawn"
       & " and extracted, the OFF layer neither; the page carries ocgx2's appearance-less widget as page 1."),
      (+"unicode-xelatex.pdf", 1, Success, Success, Success, +"",
       +"Unicode sample|English: The quick brown fox jumps over the lazy dog.|Greek: "
       & Character'Val (16#CE#) & Character'Val (16#97#) & "|Arabic: |Hebrew: |Japanese: ",
       +"XeLaTeX, Noto OpenType (CFF and TrueType outlines) for Greek, Cyrillic, Arabic, Hebrew and CJK:"
       & " matches the independent render; the Arabic and Hebrew runs read in logical order inside the"
       & " left-to-right lines; the Arabic is in presentation forms because the ToUnicode map says so.")];

   function To_PGM (Gray : String; Width, Height : Natural) return String is
      Header : constant String :=
        "P5" & ASCII.LF & Natural'Image (Width) & Natural'Image (Height) & ASCII.LF & "255" & ASCII.LF;
   begin
      return Header & Gray;
   end To_PGM;

end Pdflib.Testing.Corpus;

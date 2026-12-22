# API cheat sheet

```ada
Ctx : Pdflib.Contexts.Context;
Pdflib.Contexts.Create (Ctx, Pdflib.Limits.Default_Profile, Result);   --  optional shared limits
Tok : aliased Pdflib.Cancellation.Token;  Pdflib.Cancellation.Request (Tok);
--  Documents/Pages/Rendering: see API.md.
Pdflib.Text.Extract (List, Extracted, Messages, Result);   --  Incomplete_Text: some glyphs are U+FFFD
Put_Line (Pdflib.Text.UTF_8 (Extracted));
for K in 1 .. Pdflib.Text.Cluster_Count (Extracted) loop   --  quads, baselines, mapping source
   Q := Pdflib.Text.Cluster (Extracted, K).Box;
end loop;
Pdflib.Search.Find (Doc, "query", 1, Pdflib.Pages.Count (Doc), Found, Messages, Result,
                    (Case_Fold => True, Normalize_NFC => True, Normalize_Whitespace => True, others => <>));
--  Found.Match_Count, Found.Get (K).Page, Found.Quad (K, Part); Found.Truncated -> From => Found.Next
H := Pdflib.Selection.Hit_Test (Extracted, (X, Y));          --  H.Cluster, H.Side, H.Position (caret)
S := Pdflib.Selection.Range_Text (Extracted, H1.Position, H2.Position);   --  also Range_Quads
```

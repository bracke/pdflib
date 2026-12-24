# API cheat sheet

Every call returns `Result : Pdflib.Status`, and most also return `Messages : Diagnostics.Diagnostic_List`.
`Cancel => Token'Access` is optional on every long call. Pages are numbered from 1. The complete,
compiled example is `examples/src/pdf_quickstart.adb`.

```ada
--  Limits and shared accounting (optional)
P := Pdflib.Limits.Default_Profile;  P.Max_Concurrent_Operations := 8;
Pdflib.Limits.Validate (P) = Pdflib.Success                     --  within Maximum_Profile
Pdflib.Contexts.Create (Ctx, P, Result);                        --  one memory/concurrency account

--  Documents
Pdflib.Documents.Open_File (Doc, "a.pdf", Ctx, Result);         --  or (Doc, Path, Profile, Result)
Pdflib.Documents.Open_Memory (Doc, Bytes, Ctx, Result);
Pdflib.Documents.Open_File (Doc, "a.pdf", Ctx, Result, Repair => False);   --  damaged files fail
Doc.Was_Repaired;                                                --  a repair was applied at open (D28)
Pdflib.Documents.Set_Standard_Font_Directory (Doc, "share/fonts/urw-base35", Result);
Pdflib.Documents.Set_CJK_Font (Doc, Pdflib.Documents.Japan1, Pdflib.Documents.Sans,
                               "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc", Result, Face_Index => 0);
Doc.Open_Diagnostics;  Doc.Minor_Version;  Doc.Close;

--  Pages and metadata
N := Pdflib.Pages.Count (Doc);
Pdflib.Pages.Get (Doc, 1, Page, Result);                        --  boxes, Rotation, UserUnit, Width/Height
Pdflib.Pages.Pixel_Size (Page, DPI, W, H, Result);
Pdflib.Metadata.Get_Info (Doc, Info, Messages, Result);          --  Info.Texts (Title).Text, Creation_Date

--  Display lists (compile a page once; immutable, valid after Close)
Pdflib.Display_Lists.Build (List, Doc, 1, Messages, Result, Pdflib.Display_Lists.Best_Effort);
Pdflib.Display_Lists.Build (List, Doc, 1, Messages, Result, Use_Output_Intent => False);   --  naive CMYK (D30)
List.Is_Built;  List.Is_Complete;  Pdflib.Display_Lists.Length (List);

--  Rendering
Pdflib.Rendering.Render (List, 150.0, Surface, Messages, Result);
Pdflib.Rendering.Render_Tile (List, Device, (X => 0, Y => 0, Width => 256, Height => 256),
                              Surface, Messages, Result);
Pdflib.Rendering.Thumbnail (List, 128, 128, Surface, Messages, Result);
Surface.Width;  Surface.Pixel (X, Y).R;                          --  premultiplied RGBA

--  Text, search, selection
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

--  Navigation, annotations, forms (inert values; no action is ever run)
Pdflib.Navigation.Get_Outline (Doc, Outline, Messages, Result);
Pdflib.Navigation.Get_Links (Doc, 1, Links, Messages, Result);
Pdflib.Annotations.Get_Annotations (Doc, 1, Annots, Messages, Result);
Pdflib.Forms.Get_Fields (Doc, Form, Fields, Messages, Result);

--  Cancellation (from another task)
Tok : aliased Pdflib.Cancellation.Token;   Pdflib.Cancellation.Request (Tok);   --  the call returns Cancelled
```

### Tracking the opened source

For an application with a held file descriptor, implement `Pdflib.Inputs.Reader`. Bind
one regular file, check its identity and revision around reads, serialize seek/read
or use positional I/O, and permanently invalidate the reader on a mismatch. Keep
the reader alive until all operations and Document.Close have returned. Open with
`Doc.Open_Source (Reader, Ctx, Result)`. Use `Doc.Fingerprint (Digest, Result)`
for the SHA-256 of exact input bytes. Check `Doc.Source_Current` before and after
using results, including cached pages. On failure discard them and require reopen.
The same fingerprint API works on owned Open_Memory bytes. Open_File has no
version provider and deliberately cannot attest source identity.

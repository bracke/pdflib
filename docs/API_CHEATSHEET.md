# API cheat sheet

```ada
Ctx : Pdflib.Contexts.Context;
Pdflib.Contexts.Create (Ctx, Pdflib.Limits.Default_Profile, Result);   --  optional shared limits
Tok : aliased Pdflib.Cancellation.Token;  Pdflib.Cancellation.Request (Tok);
--  Documents/Pages/Rendering/Text: see API.md as phases land.
```

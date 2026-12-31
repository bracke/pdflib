with Pdflib.Geometry;
with Pdflib.Internal.Display_Data;
with Pdflib.Internal.Font_Substitutes;
with Pdflib.Internal.Image_Cache;
with Pdflib.Internal.Objects;
with Pdflib.Internal.Optional_Content;
with Pdflib.Optional_Content;
with Pdflib.Internal.Output_Intents;
with Pdflib.Internal.Redaction_Log;
with Pdflib.Internal.Resolver;

--  @summary
--  Content-stream compiler: the closed operator set of ISO 32000-1 into
--  display-list commands (plan §11).
--
--  @description
--  The page's content streams are decoded and concatenated, separated by a
--  line feed, and read as one token sequence, so graphics and text state
--  continue across stream boundaries. Each keyword is looked up in a fixed
--  operator table; operands are typed objects collected on a bounded stack
--  (Content_Operands) and checked for exact arity, types and numeric domains.
--  Operators are checked against the current context (page description,
--  path object, text object, compatibility section). Nothing in a stream can
--  call a function, start a process, read a file or run code.
--
--  Optional content (marked content /OC, XObject and annotation /OC) is
--  evaluated with the document's default configuration for the build's
--  intent: hidden content still changes the graphics state (q/Q, cm,
--  clips) but paints nothing. After the page content, the normal
--  appearances of the page's annotations are appended (§15), each in its
--  own default graphics state, mapped onto the annotation rectangle.
--
--  Features that are not supported (text glyph placement, ExtGState /Font,
--  visibility expressions) are Unsupported_Feature in Strict mode. In
--  Best_Effort mode an operator whose omission leaves the graphics state
--  known is recorded (text runs) or omitted, a warning is issued and the
--  list is marked incomplete; others still fail.
package Pdflib.Internal.Content is

   type Build_Mode is (Strict, Best_Effort);

   --  Compiles one page into Target.
   --  @param Walk Resolution state of the build operation.
   --  @param Page_Dictionary The page dictionary (for Contents).
   --  @param Resources The page's effective (inherited) /Resources.
   --  @param To_Canonical Default user space to canonical page space.
   --  @param Mode Strict or Best_Effort.
   --  @param Catalog The document catalog (optional content, AcroForm).
   --  @param Intent View or Print: selects optional content and annotations.
   --  @param Annotations Whether annotation appearances are appended.
   --  @param Rotated Whether the page has a non-zero /Rotate.
   --  @param Cache The document's image cache, or null for none.
   --  @param Substitutes The caller's substitute fonts.
   --  @param Target An empty snapshot whose pool is bound.
   --  @param Complete Whether every operator was fully represented.
   --  @param Result Success, Invalid_Document, Unsupported_Feature,
   --  Resource_Limit_Exceeded or Cancelled.
   --  @param Image_Resolution Device pixels per canonical unit JPXDecode
   --  images are decoded for (0: in full; Display_Lists.Build).
   --  @param Output_Intent The document's OutputIntent cache, or null:
   --  DeviceCMYK is then converted naively (SPECIFICATION D30). The page's
   --  own /OutputIntents, when it has a usable CMYK profile, take precedence
   --  over the catalog's for everything drawn on the page.
   --  @param Keep_Tints Whether images whose components mark plates keep
   --  their tint planes for the overprint simulation (SPECIFICATION D33);
   --  without it, drawing one sets Target.Wants_Tints.
   --  @param Log When not null, receives what the page shows where, for redaction (SPECIFICATION D55).
   --  @param Pictures False: image XObjects, sh shadings and soft masks are
   --  left out undecoded (Display_Lists.Build).
   --  @param Layers The user's layer choices (D69).
   procedure Compile_Page
     (Walk            : in out Resolver.Traversal;
      Page_Dictionary : Objects.Object;
      Resources       : Objects.Object;
      To_Canonical    : Geometry.Matrix;
      Mode            : Build_Mode;
      Catalog         : Objects.Object;
      Intent          : Optional_Content.Intent_Kind;
      Annotations     : Boolean;
      Rotated         : Boolean;
      Cache           : access Image_Cache.Cache;
      Substitutes     : Font_Substitutes.Settings;
      Target          : in out Display_Data.Snapshot;
      Complete        : out Boolean;
      Result          : out Status;
      Image_Resolution : Long_Float := 0.0;
      Output_Intent   : access Output_Intents.Cache := null;
      Keep_Tints      : Boolean := False;
      Log             : Redaction_Log.Log_Access := null;
      Pictures        : Boolean := True;
      Layers          : Pdflib.Optional_Content.Layer_Choices := Pdflib.Optional_Content.No_Layer_Choices);

   --  The operator table, in a fixed order; exposed for the operator
   --  inventory tests.
   type Operator is
     (Op_q, Op_Q_Restore, Op_cm, Op_w, Op_J_Cap, Op_j_Join, Op_M_Miter, Op_d, Op_ri, Op_i, Op_gs,
      Op_m, Op_l, Op_c, Op_v, Op_y, Op_h, Op_re,
      Op_S_Stroke, Op_s_Close_Stroke, Op_f, Op_F_Fill, Op_f_Star, Op_B_Fill_Stroke, Op_B_Star, Op_b_Close,
      Op_b_Star_Close, Op_n, Op_W_Clip, Op_W_Star,
      Op_BT, Op_ET, Op_Tc, Op_Tw, Op_Tz, Op_TL, Op_Tf, Op_Tr, Op_Ts, Op_Td, Op_TD_Lead, Op_Tm, Op_T_Star,
      Op_Tj, Op_TJ_Array, Op_Quote, Op_Double_Quote,
      Op_CS_Stroke, Op_cs, Op_SC_Stroke, Op_sc, Op_SCN_Stroke, Op_scn, Op_G_Stroke, Op_g, Op_RG_Stroke, Op_rg,
      Op_K_Stroke, Op_k, Op_sh, Op_Do, Op_BI, Op_ID, Op_EI,
      Op_BMC, Op_BDC, Op_EMC, Op_MP, Op_DP, Op_BX, Op_EX, Op_d0, Op_d1);

   --  The operator's spelling in content streams.
   --  @param Item An operator.
   --  @return Its case-sensitive keyword.
   function Spelling (Item : Operator) return String;

   --  Looks up a keyword.
   --  @param Word A content-stream keyword.
   --  @param Item The operator when Found.
   --  @param Found Whether Word is an operator.
   procedure Lookup (Word : String; Item : out Operator; Found : out Boolean);

end Pdflib.Internal.Content;

with Ada.Strings.Unbounded;

--  @summary
--  The substitute fonts a caller names for fonts a document does not embed.
--
--  @description
--  Settings travel from a document's state to every page build: the
--  standard font directory (the URW base35 files under their own names) and
--  one caller-chosen font file and face for each CJK collection and style
--  (SPECIFICATION D31). Only these caller-given paths are ever opened.
package Pdflib.Internal.Font_Substitutes is

   --  The Adobe character collections a CJK substitute can stand for.
   --  @enum Japan1 Adobe-Japan1.
   --  @enum GB1 Adobe-GB1.
   --  @enum CNS1 Adobe-CNS1.
   --  @enum Korea1 Adobe-Korea1.
   type Collection is (Japan1, GB1, CNS1, Korea1);

   --  The design of a CJK substitute.
   --  @enum Sans Gothic, hei or dotum designs.
   --  @enum Serif Mincho, song, ming or batang designs.
   type Style is (Sans, Serif);

   --  One substitute font: a file and the face to use in it.
   --  @field Path The caller's font file, or "" for none.
   --  @field Face The face of a collection file, counted from 0.
   type Role is record
      Path : Ada.Strings.Unbounded.Unbounded_String;
      Face : Natural := 0;
   end record;

   type Role_Table is array (Collection, Style) of Role;

   --  Everything a page build may substitute from.
   --  @field Directory The standard font directory, or "".
   --  @field CJK The CJK substitutes by collection and style.
   type Settings is record
      Directory : Ada.Strings.Unbounded.Unbounded_String;
      CJK       : Role_Table;
   end record;

   --  No substitutes at all.
   None : constant Settings := (others => <>);

   --  @param Item Settings.
   --  @return The standard font directory, or "".
   function Directory (Item : Settings) return String is (Ada.Strings.Unbounded.To_String (Item.Directory));

end Pdflib.Internal.Font_Substitutes;

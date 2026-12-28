with Ada.Containers;
with Ada.Strings.Unbounded;
with GNAT.CRC32;

with Synapse.Brain.Experiences;
with Synapse.Brain.Fragments;
with Synapse.Brain.Lists;
with Synapse.Brain.Source;
with Synapse.Core.Little_Endian;
with Synapse.Core.Text_Lists;

package body Synapse.Brain.Base_Format is

   use Ada.Strings.Unbounded;
   use Core.Little_Endian;
   use type U32;
   use type U64;
   use type Base.Holder_Kind;

   --  The bytes are no base, although their checksum fits.
   Malformed : exception;

   function Checksum (Bytes : String) return U32 is
      Crc : GNAT.CRC32.CRC32;
   begin
      GNAT.CRC32.Initialize (Crc);
      GNAT.CRC32.Update (Crc, Bytes);
      return U32 (GNAT.CRC32.Get_Value (Crc));
   end Checksum;

   ---------------------------------------------------------------------------
   --  Writing
   ---------------------------------------------------------------------------

   procedure Put (To : in out Unbounded_String; N : Natural) is
   begin
      Append (To, Put_U32 (U32 (N)));
   end Put;

   procedure Put (To : in out Unbounded_String; N : Ada.Containers.Count_Type)
   is
   begin
      Put (To, Natural (N));
   end Put;

   procedure Put (To : in out Unbounded_String; Flag : Boolean) is
   begin
      Put (To, Natural'(Boolean'Pos (Flag)));
   end Put;

   procedure Put (To : in out Unbounded_String; Text : String) is
   begin
      Put (To, Natural'(Text'Length));
      Append (To, Text);
   end Put;

   procedure Put (To : in out Unbounded_String; Text : Unbounded_String) is
   begin
      Put (To, Length (Text));
      Append (To, Text);
   end Put;

   procedure Put (To : in out Unbounded_String; Items : Core.Text_Lists.Vector)
   is
   begin
      Put (To, Items.Length);
      for Text of Items loop
         Put (To, Text);
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; Items : Core.Text_Lists.Set) is
   begin
      Put (To, Items.Length);
      for Text of Items loop
         Put (To, Text);
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; T : Fragments.Trigger) is
   begin
      Put (To, T.Id);
      Put (To, T.Terms);
      Put (To, T.Any);
      Put (To, Natural'(Situation'Pos (T.State)));
      Put (To, T.Origin);
   end Put;

   procedure Put (To : in out Unbounded_String; F : Fragments.Fragment) is
   begin
      Put (To, F.Id);
      Put (To, F.Text);
      Put (To, F.Topic);
      Put (To, F.Is_Private);
      Put (To, F.Source);
      Put (To, F.Title);
      Put (To, F.Triggers.Length);
      for T of F.Triggers loop
         Put (To, T);
      end loop;
      Put (To, F.Tested);
      Put (To, F.Version);
      Put (To, F.Foreign);
      Put (To, F.Guess);
   end Put;

   procedure Put (To : in out Unbounded_String; Pasts : Base.Past_Maps.Map)
   is
   begin
      Put (To, Pasts.Length);
      for C in Pasts.Iterate loop
         Put (To, Base.Past_Maps.Key (C));
         Put (To, Pasts (C).Made);
         Put (To, Pasts (C).Users);
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; Pins : Base.Pin_Maps.Map) is
   begin
      Put (To, Pins.Length);
      for C in Pins.Iterate loop
         Put (To, Base.Pin_Maps.Key (C));
         Put (To, Natural'(Severity'Pos (Pins (C))));
      end loop;
   end Put;

   procedure Put
     (To : in out Unbounded_String; Openers : Base.Opener_Maps.Map) is
   begin
      Put (To, Openers.Length);
      for C in Openers.Iterate loop
         Put (To, Base.Opener_Maps.Key (C));
         Put (To, Openers (C));
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; Taken : Base.Intake_Maps.Map)
   is
   begin
      Put (To, Taken.Length);
      for C in Taken.Iterate loop
         Put (To, Base.Intake_Maps.Key (C));
         Put (To, Taken (C).Id);
         Put (To, Taken (C).At_Time);
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; Links : Base.Link_Maps.Map)
   is
   begin
      Put (To, Links.Length);
      for C in Links.Iterate loop
         Put (To, Base.Link_Maps.Key (C));
         Put (To, Links (C));
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; L : Lists.List) is
      Places : constant Lists.Place_Vectors.Vector := Lists.Places (L);
   begin
      Put (To, Places.Length);
      for P of Places loop
         Put (To, P.Id);
         Put (To, P.Episode);
         Put (To, P.In_Front);
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; It : Source.Item) is
   begin
      Put (To, It.Id);
      Put (To, It.Title);
      Put (To, It.Link);
      Put (To, It.Topic);
      Put (To, It.Locator);
      Put (To, It.Changed);
   end Put;

   procedure Put (To : in out Unbounded_String; S : Base.Episode) is
   begin
      Put (To, S.Last);
      Put (To, S.Trace);
      Put (To, S.Replayed);
      Put (To, S.Shown);
      Put (To, S.Stopped);
      Put (To, S.Firings.Length);
      for F of S.Firings loop
         Put (To, F.Trigger_Id);
         Put (To, F.Target);
      end loop;
      Put (To, S.Waiting.Length);
      for C in S.Waiting.Iterate loop
         Put (To, Base.Waiting_Maps.Key (C));
         Put (To, S.Waiting (C));
      end loop;
   end Put;

   --  Words without what the experiences and the intentions hold.
   function Without_Experiences
     (Words : Base.Word_Maps.Map) return Base.Word_Maps.Map
   is
      Result : Base.Word_Maps.Map;
   begin
      for C in Words.Iterate loop
         declare
            Kept : Base.Holder_Sets.Set;
         begin
            for H of Words (C) loop
               if H.Kind not in Base.Of_Experience | Base.Of_Intention then
                  Kept.Include (H);
               end if;
            end loop;
            if not Kept.Is_Empty then
               Result.Insert (Base.Word_Maps.Key (C), Kept);
            end if;
         end;
      end loop;
      return Result;
   end Without_Experiences;

   procedure Put (To : in out Unbounded_String; Acts : Base.Act_Maps.Map) is
   begin
      Put (To, Acts.Length);
      for C in Acts.Iterate loop
         Put (To, Base.Act_Maps.Key (C));
         Put (To, Acts (C).Length);
         for A of Acts (C) loop
            Put (To, A.Episode);
            Put (To, A.At_Time);
         end loop;
      end loop;
   end Put;

   procedure Put (To : in out Unbounded_String; Words : Base.Word_Maps.Map) is
   begin
      Put (To, Words.Length);
      for C in Words.Iterate loop
         Append (To, Put_U32 (Base.Word_Maps.Key (C).Hash));
         Put (To, Base.Word_Maps.Key (C).Word);
         Put (To, Words (C).Length);
         for H of Words (C) loop
            Put (To, Natural'(Base.Holder_Kind'Pos (H.Kind)));
            Put (To, H.Id);
            Put (To, H.Place);
         end loop;
      end loop;
   end Put;

   function To_Bytes (B : Base.Base) return String is
      Data : Unbounded_String;
   begin
      Put (Data, B.Offset);
      Put (Data, B.Ordinal);
      Put (Data, B.Built);
      Put (Data, B.Last_Sleep.Length);
      for C in B.Last_Sleep.Iterate loop
         Put (Data, Base.Last_Sleep_Maps.Key (C));
         Put (Data, B.Last_Sleep (C));
      end loop;
      Put (Data, B.Fragments.Length);
      for F of B.Fragments loop
         Put (Data, F);
      end loop;
      Put (Data, B.Pasts);
      Put (Data, B.Pins);
      Put (Data, B.Openers);
      Put (Data, B.Taken);
      Put (Data, B.List);
      Put (Data, B.Counts.Length);
      for C in B.Counts.Iterate loop
         Put (Data, Base.Count_Maps.Key (C));
         Put (Data, B.Counts (C).Fired);
         Put (Data, B.Counts (C).Helped);
      end loop;
      Put (Data, B.Left.Length);
      for L of B.Left loop
         Put (Data, L.Trigger);
         Put (Data, L.Locator);
         Put (Data, L.Topic);
      end loop;
      Put (Data, B.Pointers.Length);
      for P of B.Pointers loop
         Put (Data, P.Terms);
         Put (Data, P.Exact);
         Put (Data, P.Items);
         Put (Data, P.Topic);
      end loop;
      Put (Data, B.Items.Length);
      for It of B.Items loop
         Put (Data, It);
      end loop;
      Put (Data, B.Episodes.Length);
      for C in B.Episodes.Iterate loop
         Put (Data, Base.Episode_Maps.Key (C));
         Put (Data, B.Episodes (C));
      end loop;
      Put (Data, B.Open.Length);
      for O of B.Open loop
         Put (Data, O.Target);
         Put (Data, O.Other);
      end loop;
      Put (Data, B.Links);
      Put (Data, B.Gaps);
      Put (Data, B.Acts);
      Put (Data, B.Document_Counts.Length);
      for C in B.Document_Counts.Iterate loop
         Put (Data, Base.Word_Counts.Key (C));
         Put (Data, B.Document_Counts (C));
      end loop;
      Put (Data, B.Documents);
      Put (Data, Without_Experiences (B.Words));

      declare
         Rest : constant String := To_String (Data);
      begin
         return
           Magic & Put_U32 (Version) & Put_U32 (Checksum (Rest))
           & Put_U64 (U64 (Rest'Length)) & Rest;
      end;
   end To_Bytes;

   ---------------------------------------------------------------------------
   --  Reading
   ---------------------------------------------------------------------------

   --  The bytes after the header, and the place of the next one to read.
   type Input is record
      Data : Unbounded_String;
      Next : Positive := 1;
   end record;

   function Taken (From : in out Input; Count : Natural) return String is
      First : constant Positive := From.Next;
   begin
      if Count > Length (From.Data) - First + 1 then
         raise Malformed;
      end if;
      From.Next := First + Count;
      return Slice (From.Data, First, First + Count - 1);
   end Taken;

   procedure Get (From : in out Input; N : out U32) is
      Bytes : constant String := Taken (From, 4);
   begin
      N := Get_U32 (Bytes, Bytes'First);
   end Get;

   procedure Get (From : in out Input; N : out Natural) is
      Value : U32;
   begin
      Get (From, Value);
      if Value > U32 (Natural'Last) then
         raise Malformed;
      end if;
      N := Natural (Value);
   end Get;

   --  The next number, which is the length of a collection.
   function Count (From : in out Input) return Natural is
   begin
      return N : Natural do
         Get (From, N);
      end return;
   end Count;

   --  The next number, which is the position of a value of an enumeration
   --  that ends at Last.
   function Place (From : in out Input; Last : Natural) return Natural is
   begin
      return N : Natural do
         Get (From, N);
         if N > Last then
            raise Malformed;
         end if;
      end return;
   end Place;

   procedure Get (From : in out Input; Flag : out Boolean) is
   begin
      Flag := Boolean'Val (Place (From, 1));
   end Get;

   function Text (From : in out Input) return String is
      Size : constant Natural := Count (From);
   begin
      return Taken (From, Size);
   end Text;

   procedure Get (From : in out Input; T : out Unbounded_String) is
   begin
      T := To_Unbounded_String (Text (From));
   end Get;

   procedure Get (From : in out Input; Items : out Core.Text_Lists.Vector) is
   begin
      Items.Clear;
      for I in 1 .. Count (From) loop
         Items.Append (To_Unbounded_String (Text (From)));
      end loop;
   end Get;

   procedure Get (From : in out Input; Items : out Core.Text_Lists.Set) is
   begin
      Items.Clear;
      for I in 1 .. Count (From) loop
         Items.Include (Text (From));
      end loop;
   end Get;

   procedure Get (From : in out Input; T : out Fragments.Trigger) is
   begin
      Get (From, T.Id);
      Get (From, T.Terms);
      Get (From, T.Any);
      T.State :=
        Situation'Val (Place (From, Situation'Pos (Situation'Last)));
      Get (From, T.Origin);
   end Get;

   procedure Get (From : in out Input; F : out Fragments.Fragment) is
   begin
      Get (From, F.Id);
      Get (From, F.Text);
      Get (From, F.Topic);
      Get (From, F.Is_Private);
      Get (From, F.Source);
      Get (From, F.Title);
      F.Triggers.Clear;
      for I in 1 .. Count (From) loop
         declare
            T : Fragments.Trigger;
         begin
            Get (From, T);
            F.Triggers.Append (T);
         end;
      end loop;
      Get (From, F.Tested);
      Get (From, F.Version);
      Get (From, F.Foreign);
      Get (From, F.Guess);
   end Get;

   procedure Get (From : in out Input; Pasts : out Base.Past_Maps.Map) is
   begin
      Pasts.Clear;
      for I in 1 .. Count (From) loop
         declare
            Id : constant String := Text (From);
            P  : Base.Past;
         begin
            Get (From, P.Made);
            Get (From, P.Users);
            Pasts.Include (Id, P);
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; Pins : out Base.Pin_Maps.Map) is
   begin
      Pins.Clear;
      for I in 1 .. Count (From) loop
         declare
            Id : constant String := Text (From);
         begin
            Pins.Include
              (Id,
               Severity'Val (Place (From, Severity'Pos (Severity'Last))));
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; Openers : out Base.Opener_Maps.Map) is
   begin
      Openers.Clear;
      for I in 1 .. Count (From) loop
         declare
            Locator  : constant String := Text (From);
            Episodes : Core.Text_Lists.Set;
         begin
            Get (From, Episodes);
            Openers.Include (Locator, Episodes);
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; Intakes : out Base.Intake_Maps.Map) is
   begin
      Intakes.Clear;
      for I in 1 .. Count (From) loop
         declare
            Locator : constant String := Text (From);
            One     : Base.Intake;
         begin
            Get (From, One.Id);
            Get (From, One.At_Time);
            Intakes.Include (Locator, One);
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; Links : out Base.Link_Maps.Map) is
   begin
      Links.Clear;
      for I in 1 .. Count (From) loop
         declare
            Id    : constant String := Text (From);
            Other : Core.Text_Lists.Set;
         begin
            Get (From, Other);
            Links.Include (Id, Other);
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; L : out Lists.List) is
      Places : Lists.Place_Vectors.Vector;
   begin
      for I in 1 .. Count (From) loop
         declare
            P : Lists.Place;
         begin
            Get (From, P.Id);
            Get (From, P.Episode);
            Get (From, P.In_Front);
            Places.Append (P);
         end;
      end loop;
      L := Lists.From_Places (Places);
   end Get;

   procedure Get (From : in out Input; It : out Source.Item) is
   begin
      Get (From, It.Id);
      Get (From, It.Title);
      Get (From, It.Link);
      Get (From, It.Topic);
      Get (From, It.Locator);
      Get (From, It.Changed);
   end Get;

   procedure Get (From : in out Input; S : out Base.Episode) is
   begin
      Get (From, S.Last);
      Get (From, S.Trace);
      Get (From, S.Replayed);
      Get (From, S.Shown);
      Get (From, S.Stopped);
      S.Firings.Clear;
      for I in 1 .. Count (From) loop
         declare
            F : Base.Firing;
         begin
            Get (From, F.Trigger_Id);
            Get (From, F.Target);
            S.Firings.Append (F);
         end;
      end loop;
      S.Waiting.Clear;
      for I in 1 .. Count (From) loop
         declare
            Id    : constant String := Text (From);
            Words : Core.Text_Lists.Set;
         begin
            Get (From, Words);
            S.Waiting.Include (Id, Words);
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; Acts : out Base.Act_Maps.Map) is
   begin
      Acts.Clear;
      for I in 1 .. Count (From) loop
         declare
            Id    : constant String := Text (From);
            Items : Experiences.Act_Vectors.Vector;
         begin
            for J in 1 .. Count (From) loop
               declare
                  A : Experiences.Act;
               begin
                  Get (From, A.Episode);
                  Get (From, A.At_Time);
                  Items.Append (A);
               end;
            end loop;
            Acts.Include (Id, Items);
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; Words : out Base.Word_Maps.Map) is
   begin
      Words.Clear;
      for I in 1 .. Count (From) loop
         declare
            Key     : Base.Word_Key;
            Holders : Base.Holder_Sets.Set;
         begin
            Get (From, Key.Hash);
            Get (From, Key.Word);
            for J in 1 .. Count (From) loop
               declare
                  H : Base.Holder;
               begin
                  H.Kind :=
                    Base.Holder_Kind'Val
                      (Place
                         (From,
                          Base.Holder_Kind'Pos (Base.Holder_Kind'Last)));
                  Get (From, H.Id);
                  Get (From, H.Place);
                  Holders.Include (H);
               end;
            end loop;
            Words.Include (Key, Holders);
         end;
      end loop;
   end Get;

   procedure Get (From : in out Input; B : out Base.Base) is
   begin
      Get (From, B.Offset);
      Get (From, B.Ordinal);
      Get (From, B.Built);
      for I in 1 .. Count (From) loop
         declare
            Origin : constant String := Text (From);
            Date   : Unbounded_String;
         begin
            Get (From, Date);
            B.Last_Sleep.Include (Origin, Date);
         end;
      end loop;
      for I in 1 .. Count (From) loop
         declare
            F : Fragments.Fragment;
         begin
            Get (From, F);
            B.Fragments.Include (To_String (F.Id), F);
         end;
      end loop;
      Get (From, B.Pasts);
      Get (From, B.Pins);
      Get (From, B.Openers);
      Get (From, B.Taken);
      Get (From, B.List);
      for I in 1 .. Count (From) loop
         declare
            Trigger : constant String := Text (From);
            C       : Base.Count;
         begin
            Get (From, C.Fired);
            Get (From, C.Helped);
            B.Counts.Include (Trigger, C);
         end;
      end loop;
      for I in 1 .. Count (From) loop
         declare
            L : Base.Leftover;
         begin
            Get (From, L.Trigger);
            Get (From, L.Locator);
            Get (From, L.Topic);
            B.Left.Append (L);
         end;
      end loop;
      for I in 1 .. Count (From) loop
         declare
            P : Base.Pointer;
         begin
            Get (From, P.Terms);
            Get (From, P.Exact);
            Get (From, P.Items);
            Get (From, P.Topic);
            B.Pointers.Append (P);
         end;
      end loop;
      for I in 1 .. Count (From) loop
         declare
            It : Source.Item;
         begin
            Get (From, It);
            B.Items.Include (To_String (It.Locator), It);
         end;
      end loop;
      for I in 1 .. Count (From) loop
         declare
            Id : constant String := Text (From);
            S  : Base.Episode;
         begin
            Get (From, S);
            B.Episodes.Include (Id, S);
         end;
      end loop;
      for I in 1 .. Count (From) loop
         declare
            O : Base.Contradiction;
         begin
            Get (From, O.Target);
            Get (From, O.Other);
            B.Open.Append (O);
         end;
      end loop;
      Get (From, B.Links);
      Get (From, B.Gaps);
      Get (From, B.Acts);
      for I in 1 .. Count (From) loop
         declare
            Word : constant String := Text (From);
            N    : Natural;
         begin
            Get (From, N);
            B.Document_Counts.Include (Word, N);
         end;
      end loop;
      Get (From, B.Documents);
      Get (From, B.Words);
      if From.Next /= Length (From.Data) + 1 then
         raise Malformed;
      end if;
   end Get;

   function From_Bytes (Bytes : String) return Maybe_Base is
      First : constant Positive := Bytes'First;
      Rest  : constant Integer  := First + Header_Size;
   begin
      if Bytes'Length < Header_Size
        or else Bytes (First .. First + 7) /= Magic
        or else Get_U32 (Bytes, First + 8) /= Version
        or else Get_U64 (Bytes, First + 16)
                /= U64 (Bytes'Length - Header_Size)
        or else Get_U32 (Bytes, First + 12)
                /= Checksum (Bytes (Rest .. Bytes'Last))
      then
         return (Found => False);
      end if;
      declare
         From   : Input :=
           (Data => To_Unbounded_String (Bytes (Rest .. Bytes'Last)),
            Next => 1);
         Result : Base.Base;
      begin
         Get (From, Result);
         return (Found => True, Value => Result);
      end;
   exception
      when Malformed =>
         return (Found => False);
   end From_Bytes;

end Synapse.Brain.Base_Format;

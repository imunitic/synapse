package body Synapse.Core.Edit is

   LF : constant Character := Character'Val (10);

   function Replace
     (Text, Old, New_Text : String; All_Matches : Boolean) return Outcome
   is
      Result  : Outcome;
      Starts  : Line_Lists.Vector;
      Line    : Positive := 1;
      Counted : Integer  := Text'First;
      I       : Integer  := Text'First;
   begin
      if Old'Length = 0 then
         Result.Kind := Empty_Old_Text;
         return Result;
      end if;

      --  Where each non-overlapping match starts, as an index into Text,
      --  with the line it starts on.
      declare
         Positions : Line_Lists.Vector;
      begin
         while I <= Text'Last - Old'Length + 1 loop
            if Text (I .. I + Old'Length - 1) = Old then
               for K in Counted .. I - 1 loop
                  if Text (K) = LF then
                     Line := Line + 1;
                  end if;
               end loop;
               Counted := I;
               Positions.Append (I);
               Starts.Append (Line);
               I := I + Old'Length;
            else
               I := I + 1;
            end if;
         end loop;

         if Positions.Is_Empty then
            Result.Kind := No_Match;
            return Result;
         end if;

         if not All_Matches and then Natural (Positions.Length) > 1 then
            Result.Kind  := Several_Matches;
            Result.Lines := Starts;
            return Result;
         end if;

         declare
            From : Integer := Text'First;
         begin
            for P of Positions loop
               Append (Result.Text, Text (From .. P - 1));
               Append (Result.Text, New_Text);
               From := P + Old'Length;
            end loop;
            Append (Result.Text, Text (From .. Text'Last));
         end;
         Result.Kind := Replaced;
         return Result;
      end;
   end Replace;

end Synapse.Core.Edit;

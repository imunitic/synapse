with Ada.Strings.Unbounded;

package body Synapse.Pipeline.Scripts is

   procedure Append (Item : in out Script; Step : String; E : Entry_Type) is
   begin
      if not Item.Answers.Contains (Step) then
         Item.Answers.Insert (Step, Answer_Vectors.Empty_Vector);
      end if;
      Item.Answers (Step).Append (E);
   end Append;

   procedure Add
     (Item   : in out Script; Step : String;
      Answer : Sessions.Session_Result; Pause : Duration := 0.0) is
   begin
      Append
        (Item, Step,
         (Answer   => Answer,
          Question => Synapse.Core.Optional_Text.None,
          Pause    => Pause));
   end Add;

   procedure Add_Question
     (Item  : in out Script; Step : String;
      Text  : String; Pause : Duration := 0.0) is
   begin
      Append
        (Item, Step,
         (Answer   => <>,
          Question =>
            Synapse.Core.Optional_Text.Of_Value
              (Ada.Strings.Unbounded.To_Unbounded_String (Text)),
          Pause    => Pause));
   end Add_Question;

   function Question
     (Item : Script; Step : String; Index : Positive)
      return Synapse.Core.Optional_Text.Option is
     (Item.Answers.Element (Step) (Index).Question);

   function Count (Item : Script; Step : String) return Natural is
     (if Item.Answers.Contains (Step)
      then Natural (Item.Answers.Element (Step).Length) else 0);

   function Answer
     (Item : Script; Step : String; Index : Positive)
      return Sessions.Session_Result is
     (Item.Answers.Element (Step) (Index).Answer);

   function Pause
     (Item : Script; Step : String; Index : Positive) return Duration is
     (Item.Answers.Element (Step) (Index).Pause);

end Synapse.Pipeline.Scripts;

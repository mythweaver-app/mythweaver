defmodule Mythweaver.AI.SentenceCutTest do
  use ExUnit.Case, async: true

  alias Mythweaver.AI.SentenceCut

  describe "ends/2" do
    test "finds ends after terminal punctuation and its closers, confirmed by whitespace" do
      assert SentenceCut.ends("One. Two! *Three.* Four", 0) == [4, 9, 18]
    end

    test "skips ends before the offset" do
      assert SentenceCut.ends("One. Two! *Three.* Four", 5) == [9, 18]
    end

    test "a line end after text is a sentence end" do
      assert SentenceCut.ends("She nods*\nHe", 0) == [9]
    end

    test "punctuation not followed by whitespace is no end" do
      assert SentenceCut.ends("Mr.Smith 3.5", 0) == []
      assert SentenceCut.ends("Done.", 0) == []
    end

    test "a CJK terminal ends before the next character" do
      assert SentenceCut.ends("はい。そう", 0) == [byte_size("はい。")]
    end
  end

  describe "trim/1" do
    test "drops the unfinished sentence" do
      assert SentenceCut.trim("One. Two thr") == "One."
    end

    test "keeps text that already ends a sentence" do
      assert SentenceCut.trim("Done.") == "Done."
    end

    test "keeps text with no sentence end" do
      assert SentenceCut.trim("no end here") == "no end here"
    end

    test "keeps closing quotes" do
      assert SentenceCut.trim("\"Go.\" She") == "\"Go.\""
    end
  end
end

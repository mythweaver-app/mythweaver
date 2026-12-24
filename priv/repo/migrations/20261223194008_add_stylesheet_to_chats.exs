defmodule Mythweaver.Repo.Migrations.AddStylesheetToChats do
  use Ecto.Migration

  def change do
    alter table(:chats) do
      add :stylesheet, :text
    end
  end
end

defmodule Mythweaver.Repo.Migrations.AddToolCalling do
  use Ecto.Migration

  def change do
    alter table(:message_bodies) do
      add :tool_calls, {:array, :map}, null: false, default: []
    end

    alter table(:chats) do
      add :tool_calling, :string, null: false, default: "default"
    end
  end
end

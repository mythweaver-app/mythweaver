defmodule Mythweaver.Repo.Migrations.AddCapabilityChecksToAiModels do
  use Ecto.Migration

  def change do
    alter table(:ai_models) do
      add :capability_checks, :map, null: false, default: %{}
    end
  end
end

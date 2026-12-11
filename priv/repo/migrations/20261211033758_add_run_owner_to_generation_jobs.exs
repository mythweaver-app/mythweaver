defmodule Mythweaver.Repo.Migrations.AddRunOwnerToGenerationJobs do
  use Ecto.Migration

  # Who pays for a job's run (`Mythweaver.AI.run_owner/2`), set when the job is queued. Jobs still
  # waiting from before take the old rule: the chat's owner, else (left nil) the initiator.
  def up do
    alter table(:generation_jobs) do
      add :run_owner_id, references(:users, type: :uuid, on_delete: :nilify_all)
    end

    create index(:generation_jobs, [:run_owner_id])
    flush()

    execute("""
    UPDATE generation_jobs j SET run_owner_id = c.user_id
    FROM chats c
    WHERE c.id = j.chat_id AND c.user_id IS NOT NULL AND j.status IN ('queued', 'running', 'review')
    """)
  end

  def down do
    drop index(:generation_jobs, [:run_owner_id])

    alter table(:generation_jobs) do
      remove :run_owner_id
    end
  end
end

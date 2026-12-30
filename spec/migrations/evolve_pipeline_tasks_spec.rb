# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('db/migrate/20261229120100_evolve_pipeline_tasks_into_tasks')

# Ensaia a migração D1 sobre dados no formato antigo: desfaz, insere tarefas de card
# legadas via SQL, refaz e confere ids, hierarquia, mapeamento de status e contagens.
RSpec.describe EvolvePipelineTasksIntoTasks do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }
  let(:migration) { described_class.new.tap { |m| m.verbose = false } }

  after do
    conn.execute('DELETE FROM notifications')
    conn.execute('DELETE FROM tasks')
    Tasks::Space.where(is_default: false).destroy_all
    conn.execute('TRUNCATE pipelines, pipeline_stages, pipeline_items CASCADE')
    Contact.where('email LIKE ?', 'mig-%').delete_all
    User.where('email LIKE ?', 'mig-%').delete_all
    Task.reset_column_information
  end

  def insert_legacy(card, user, title, status:, due: nil, parent: nil)
    conn.select_value(<<~SQL.squish)
      INSERT INTO pipeline_tasks (pipeline_item_id, created_by_id, assigned_to_id, title, description, task_type, status,
                                  priority, due_date, parent_task_id, depth, created_at, updated_at)
      VALUES (#{conn.quote(card.id)}, #{conn.quote(user.id)}, #{parent ? 'NULL' : conn.quote(user.id)}, #{conn.quote(title)},
              #{parent ? 'NULL' : "E'linha 1\\nlinha 2'"}, 3, #{status}, 3, #{due ? conn.quote(due) : 'NULL'},
              #{parent ? conn.quote(parent) : 'NULL'}, #{parent ? 1 : 0}, NOW(), NOW())
      RETURNING id
    SQL
  end

  it 'converte as tarefas de card mantendo ids, hierarquia e contagens' do
    user = User.create!(name: 'Dono', email: "mig-#{SecureRandom.hex(3)}@ex.com")
    pipeline = Pipeline.create!(name: "Vendas #{SecureRandom.hex(3)}", pipeline_type: 'sales', created_by: user)
    stage = PipelineStage.create!(pipeline: pipeline, name: 'Novo', position: 1)
    card = PipelineItem.create!(pipeline: pipeline, pipeline_stage: stage,
                                contact: Contact.create!(name: 'C', email: "mig-#{SecureRandom.hex(3)}@ex.com"))
    conn.execute('DELETE FROM tasks')

    migration.migrate(:down)
    ids = {
      pending: insert_legacy(card, user, 'pendente', status: 0, due: 1.day.from_now),
      overdue: insert_legacy(card, user, 'vencida', status: 3, due: 3.days.ago),
      completed: insert_legacy(card, user, 'feita', status: 1),
      cancelled: insert_legacy(card, user, 'cancelada', status: 2)
    }
    insert_legacy(card, user, 'filha', status: 0, parent: ids[:pending])
    conn.execute(<<~SQL.squish)
      INSERT INTO notifications (user_id, notification_type, primary_actor_type, primary_actor_id, created_at, updated_at, last_activity_at)
      VALUES (#{conn.quote(user.id)}, 20, 'PipelineTask', #{conn.quote(ids[:pending])}, NOW(), NOW(), NOW())
    SQL

    migration.migrate(:up)
    Task.reset_column_information

    expect(Task.where(pipeline_item_id: card.id).count).to eq(5)
    expect(Task.find(ids[:overdue])).to have_attributes(status_category: 'todo', overdue?: true)
    expect(Task.find(ids[:completed]).status_category).to eq('done')
    expect(Task.find(ids[:cancelled]).status_category).to eq('cancelled')
    pending = Task.find(ids[:pending])
    expect(pending.priority.key).to eq('urgent')
    expect(pending.assignee_ids).to eq([user.id])
    expect(pending.follower_ids).to eq([user.id])
    expect(pending.body_text).to eq("linha 1\nlinha 2")
    expect(pending.subtasks.map(&:title)).to eq(['filha'])
    expect(pending.space).to be_is_default
    expect(Task.where(pipeline_item_id: card.id).pluck(:number).sort).to eq([1, 2, 3, 4, 5])
    expect(Notification.find_by(primary_actor_id: pending.id).primary_actor).to eq(pending)
  end
end

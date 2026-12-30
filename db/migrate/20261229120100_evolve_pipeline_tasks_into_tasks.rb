# frozen_string_literal: true

# D1/D2/D3/D5/D6: a tabela pipeline_tasks vira tasks (mesmos ids) e passa a pertencer a um
# espaço. As tarefas de card existentes vão para o espaço padrão "Comercial".
#
# Mapa de status legado → grupo (status_category): pending 0 → todo 0, completed 1 → done 1,
# cancelled 2 → cancelled 2, overdue 3 → todo 0 (atraso passa a ser calculado pela data).
class EvolvePipelineTasksIntoTasks < ActiveRecord::Migration[7.1]
  TASK_STATUSES = [
    ['A fazer', '#94a3b8', 0, true],
    ['Em andamento', '#3b82f6', 4, false],
    ['Concluída', '#22c55e', 1, false],
    ['Cancelada', '#ef4444', 2, false]
  ].freeze
  PROJECT_STATUSES = [
    ['Planejado', '#94a3b8', 0, true],
    ['Em andamento', '#3b82f6', 4, false],
    ['Concluído', '#22c55e', 1, false],
    ['Cancelado', '#ef4444', 2, false]
  ].freeze
  PRIORITIES = [
    ['Urgente', '#ef4444', 40, 'urgent'],
    ['Alta', '#f97316', 30, 'high'],
    ['Média', '#eab308', 20, 'medium'],
    ['Baixa', '#94a3b8', 10, 'low']
  ].freeze
  LEGACY_PRIORITY_KEYS = { 0 => 'low', 1 => 'medium', 2 => 'high', 3 => 'urgent' }.freeze

  def up
    space_id = create_default_space!

    rename_table :pipeline_tasks, :tasks

    change_table :tasks, bulk: true do |t|
      t.uuid :space_id
      t.uuid :project_id
      t.uuid :status_id
      t.integer :status_category
      t.uuid :priority_id
      t.integer :number
      t.uuid :requester_id
      t.datetime :start_date
      t.boolean :all_day, null: false, default: false
      t.decimal :estimate_hours, precision: 8, scale: 2
      t.jsonb :body
      t.text :body_text
      t.jsonb :custom_fields, null: false, default: {}
      t.jsonb :recurrence
      t.uuid :recurrence_source_id
      t.uuid :template_id
      t.integer :lock_version, null: false, default: 0
    end
    change_column_null :tasks, :pipeline_item_id, true
    change_column_null :tasks, :task_type, true
    change_column_default :tasks, :task_type, from: 0, to: nil

    backfill!(space_id)

    create_join_tables!
    copy_people!

    execute "UPDATE notifications SET primary_actor_type = 'Task' WHERE primary_actor_type = 'PipelineTask'"
    execute "UPDATE notifications SET secondary_actor_type = 'Task' WHERE secondary_actor_type = 'PipelineTask'"

    remove_index :tasks, name: 'index_pipeline_tasks_on_pending_status_and_due_date', if_exists: true
    remove_index :tasks, name: 'index_pipeline_tasks_on_assigned_to_id_and_status_and_due_date', if_exists: true
    remove_index :tasks, name: 'index_pipeline_tasks_on_pipeline_item_id_and_status', if_exists: true
    remove_column :tasks, :status
    remove_column :tasks, :priority
    remove_column :tasks, :assigned_to_id
    remove_column :tasks, :description

    change_column_null :tasks, :space_id, false
    change_column_null :tasks, :status_id, false
    change_column_null :tasks, :status_category, false
    change_column_null :tasks, :number, false
    change_column_default :tasks, :status_category, from: nil, to: 0

    add_foreign_key :tasks, :task_spaces, column: :space_id
    add_foreign_key :tasks, :task_projects, column: :project_id, on_delete: :nullify
    add_foreign_key :tasks, :task_statuses, column: :status_id
    add_foreign_key :tasks, :task_priorities, column: :priority_id, on_delete: :nullify
    add_foreign_key :tasks, :users, column: :requester_id, on_delete: :nullify
    add_foreign_key :tasks, :tasks, column: :recurrence_source_id, on_delete: :nullify

    add_index :tasks, %i[space_id number], unique: true
    add_index :tasks, %i[space_id status_category]
    add_index :tasks, :project_id
    add_index :tasks, :status_id
    add_index :tasks, %i[status_category due_date], where: 'status_category IN (0, 4)', name: 'index_tasks_open_by_due_date'
    add_index :tasks, %i[pipeline_item_id status_category]
    add_index :tasks, :recurrence_source_id, unique: true
    add_index :tasks, :custom_fields, using: :gin, opclass: :jsonb_path_ops
    add_index :tasks, :title, using: :gin, opclass: :gin_trgm_ops, name: 'index_tasks_on_title_trgm'
    add_index :tasks, :body_text, using: :gin, opclass: :gin_trgm_ops, name: 'index_tasks_on_body_text_trgm'
  end

  def down
    add_column :tasks, :status, :integer, null: false, default: 0
    add_column :tasks, :priority, :integer, null: false, default: 0
    add_column :tasks, :assigned_to_id, :uuid
    add_column :tasks, :description, :text

    # Tarefas sem card (criadas depois do up) não existiam no modelo antigo.
    execute 'DELETE FROM tasks WHERE pipeline_item_id IS NULL'
    execute <<~SQL.squish
      UPDATE tasks SET
        status = CASE status_category WHEN 1 THEN 1 WHEN 2 THEN 2 ELSE 0 END,
        description = body_text,
        task_type = COALESCE(task_type, 0),
        priority = COALESCE((SELECT CASE p.key WHEN 'medium' THEN 1 WHEN 'high' THEN 2 WHEN 'urgent' THEN 3 ELSE 0 END
                             FROM task_priorities p WHERE p.id = tasks.priority_id), 0),
        assigned_to_id = (SELECT a.user_id FROM task_assignees a WHERE a.task_id = tasks.id ORDER BY a.created_at LIMIT 1)
    SQL
    execute "UPDATE notifications SET primary_actor_type = 'PipelineTask' WHERE primary_actor_type = 'Task'"
    execute "UPDATE notifications SET secondary_actor_type = 'PipelineTask' WHERE secondary_actor_type = 'Task'"

    %i[task_mention_marks task_activities task_comments task_links task_dependencies task_followers task_assignees].each do |t|
      drop_table t, if_exists: true
    end

    remove_foreign_key :tasks, column: :space_id
    remove_foreign_key :tasks, column: :project_id
    remove_foreign_key :tasks, column: :status_id
    remove_foreign_key :tasks, column: :priority_id
    remove_foreign_key :tasks, column: :requester_id
    remove_foreign_key :tasks, column: :recurrence_source_id
    %i[space_id project_id status_id status_category priority_id number requester_id start_date all_day
       estimate_hours body body_text custom_fields recurrence recurrence_source_id template_id lock_version].each do |c|
      remove_column :tasks, c
    end
    change_column_default :tasks, :task_type, from: nil, to: 0
    change_column_null :tasks, :task_type, false
    change_column_null :tasks, :pipeline_item_id, false

    remove_index :tasks, name: 'index_tasks_on_title_trgm', if_exists: true
    rename_table :tasks, :pipeline_tasks
    add_index :pipeline_tasks, %i[assigned_to_id status due_date], name: 'index_pipeline_tasks_on_assigned_to_id_and_status_and_due_date'
    add_index :pipeline_tasks, %i[pipeline_item_id status], name: 'index_pipeline_tasks_on_pipeline_item_id_and_status'
    add_index :pipeline_tasks, %i[status due_date], where: '(status = 0)', name: 'index_pipeline_tasks_on_pending_status_and_due_date'

    execute 'DELETE FROM task_spaces WHERE is_default'
  end

  private

  def create_default_space!
    existing = select_value('SELECT id FROM task_spaces WHERE is_default LIMIT 1')
    return existing if existing

    space_id = select_value(<<~SQL.squish)
      INSERT INTO task_spaces (name, icon, color, prefix, visibility, is_default, next_number, created_at, updated_at)
      VALUES ('Comercial', '💼', '#3b82f6', 'COM', 0, TRUE, 1, NOW(), NOW()) RETURNING id
    SQL
    insert_statuses(space_id, 0, TASK_STATUSES)
    insert_statuses(space_id, 1, PROJECT_STATUSES)
    PRIORITIES.each_with_index do |(name, color, weight, key), idx|
      execute <<~SQL.squish
        INSERT INTO task_priorities (space_id, name, color, weight, key, position, created_at, updated_at)
        VALUES (#{quote(space_id)}, #{quote(name)}, #{quote(color)}, #{weight}, #{quote(key)}, #{idx}, NOW(), NOW())
      SQL
    end
    space_id
  end

  def insert_statuses(space_id, scope, rows)
    rows.each_with_index do |(name, color, category, default), idx|
      execute <<~SQL.squish
        INSERT INTO task_statuses (space_id, scope, name, color, category, position, is_default, created_at, updated_at)
        VALUES (#{quote(space_id)}, #{scope}, #{quote(name)}, #{quote(color)}, #{category}, #{idx}, #{default}, NOW(), NOW())
      SQL
    end
  end

  def backfill!(space_id)
    sid = quote(space_id)
    execute <<~SQL.squish
      UPDATE tasks SET
        space_id = #{sid},
        status_category = CASE status WHEN 1 THEN 1 WHEN 2 THEN 2 ELSE 0 END,
        body_text = NULLIF(description, '')
    SQL
    execute <<~SQL.squish
      UPDATE tasks SET status_id = s.id
      FROM task_statuses s
      WHERE s.space_id = #{sid} AND s.scope = 0 AND s.category = tasks.status_category
        AND s.position = (SELECT MIN(s2.position) FROM task_statuses s2
                          WHERE s2.space_id = #{sid} AND s2.scope = 0 AND s2.category = tasks.status_category)
    SQL
    LEGACY_PRIORITY_KEYS.each do |legacy, key|
      execute <<~SQL.squish
        UPDATE tasks SET priority_id = (SELECT id FROM task_priorities WHERE space_id = #{sid} AND key = #{quote(key)})
        WHERE priority = #{legacy}
      SQL
    end
    execute <<~SQL.squish
      UPDATE tasks SET number = n.rn
      FROM (SELECT id, ROW_NUMBER() OVER (ORDER BY created_at, id) AS rn FROM tasks) n
      WHERE n.id = tasks.id
    SQL
    execute <<~SQL.squish
      UPDATE task_spaces SET next_number = (SELECT COALESCE(MAX(number), 0) + 1 FROM tasks) WHERE id = #{sid}
    SQL
    # Descrição em texto → documento ProseMirror (um parágrafo por linha).
    execute <<~SQL.squish
      UPDATE tasks SET body = jsonb_build_object('type', 'doc', 'content', (
        SELECT jsonb_agg(CASE WHEN line = '' THEN jsonb_build_object('type', 'paragraph')
                              ELSE jsonb_build_object('type', 'paragraph', 'content',
                                     jsonb_build_array(jsonb_build_object('type', 'text', 'text', line))) END
                         ORDER BY ord)
        FROM regexp_split_to_table(tasks.description, E'\\n') WITH ORDINALITY AS l(line, ord)))
      WHERE description IS NOT NULL AND description <> ''
    SQL
  end

  def create_join_tables!
    create_table :task_assignees, id: :uuid do |t|
      t.references :task, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
    add_index :task_assignees, %i[task_id user_id], unique: true

    create_table :task_followers, id: :uuid do |t|
      t.references :task, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
    add_index :task_followers, %i[task_id user_id], unique: true

    create_table :task_dependencies, id: :uuid do |t|
      t.references :blocker, type: :uuid, null: false, foreign_key: { to_table: :tasks, on_delete: :cascade }
      t.references :blocked, type: :uuid, null: false, foreign_key: { to_table: :tasks, on_delete: :cascade }
      t.uuid :created_by_id
      t.timestamps
    end
    add_index :task_dependencies, %i[blocker_id blocked_id], unique: true

    create_table :task_links, id: :uuid do |t|
      t.references :task, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :linkable_type, null: false
      t.uuid :linkable_id, null: false
      t.uuid :created_by_id
      t.timestamps
    end
    add_index :task_links, %i[linkable_type linkable_id]
    add_index :task_links, %i[task_id linkable_type linkable_id], unique: true, name: 'index_task_links_unique'

    create_table :task_comments, id: :uuid do |t|
      t.references :task, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :author, type: :uuid, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :parent, type: :uuid, foreign_key: { to_table: :task_comments, on_delete: :cascade }
      t.jsonb :body, null: false, default: {}
      t.text :body_text
      t.datetime :edited_at
      t.datetime :deleted_at
      t.timestamps
    end

    create_table :task_mention_marks, id: :uuid do |t|
      t.string :source_type, null: false
      t.uuid :source_id, null: false
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
    add_index :task_mention_marks, %i[source_type source_id user_id], unique: true, name: 'index_task_mention_marks_unique'

    create_table :task_activities, id: :uuid do |t|
      t.references :task, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.uuid :actor_id
      t.string :action, null: false, limit: 40
      t.jsonb :changes_data, null: false, default: {}
      t.datetime :created_at, null: false
    end
    add_index :task_activities, %i[task_id created_at]
  end

  def copy_people!
    execute <<~SQL.squish
      INSERT INTO task_assignees (task_id, user_id, created_at, updated_at)
      SELECT t.id, t.assigned_to_id, t.created_at, t.created_at FROM tasks t
      JOIN users u ON u.id = t.assigned_to_id
      ON CONFLICT DO NOTHING
    SQL
    execute <<~SQL.squish
      INSERT INTO task_followers (task_id, user_id, created_at, updated_at)
      SELECT t.id, p.user_id, t.created_at, t.created_at
      FROM tasks t
      CROSS JOIN LATERAL (VALUES (t.created_by_id), (t.assigned_to_id)) AS p(user_id)
      JOIN users u ON u.id = p.user_id
      ON CONFLICT DO NOTHING
    SQL
  end
end

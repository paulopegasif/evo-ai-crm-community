# frozen_string_literal: true

# Gestão de tarefas e projetos (change gestao-tarefas-projetos, D2/D4/D7/D10/D11):
# espaços, membros, status, prioridades, campos, projetos, visões e templates.
class CreateTaskSpacesAndConfig < ActiveRecord::Migration[7.1]
  def change
    create_table :task_spaces, id: :uuid do |t|
      t.string :name, null: false, limit: 120
      t.string :icon, limit: 64
      t.string :color, limit: 32
      t.text :description
      t.string :prefix, null: false, limit: 6
      t.integer :visibility, null: false, default: 0
      t.boolean :is_default, null: false, default: false
      t.integer :next_number, null: false, default: 1
      t.integer :position, null: false, default: 0
      t.uuid :created_by_id
      t.datetime :archived_at
      t.timestamps
    end
    add_index :task_spaces, :prefix, unique: true
    add_index :task_spaces, :is_default, unique: true, where: 'is_default'

    create_table :task_space_members, id: :uuid do |t|
      t.references :space, type: :uuid, null: false, foreign_key: { to_table: :task_spaces, on_delete: :cascade }
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.integer :role, null: false, default: 1
      t.timestamps
    end
    add_index :task_space_members, %i[space_id user_id], unique: true

    create_table :task_statuses, id: :uuid do |t|
      t.references :space, type: :uuid, null: false, foreign_key: { to_table: :task_spaces, on_delete: :cascade }
      t.integer :scope, null: false, default: 0
      t.string :name, null: false, limit: 60
      t.string :color, limit: 32
      t.integer :category, null: false, default: 0
      t.integer :position, null: false, default: 0
      t.boolean :is_default, null: false, default: false
      t.timestamps
    end
    add_index :task_statuses, %i[space_id scope position]
    add_index :task_statuses, %i[space_id scope], unique: true, where: 'is_default', name: 'index_task_statuses_one_default'

    create_table :task_priorities, id: :uuid do |t|
      t.references :space, type: :uuid, null: false, foreign_key: { to_table: :task_spaces, on_delete: :cascade }
      t.string :name, null: false, limit: 60
      t.string :color, limit: 32
      t.integer :weight, null: false, default: 0
      t.string :key, limit: 20
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :task_priorities, %i[space_id position]

    create_table :task_field_definitions, id: :uuid do |t|
      t.references :space, type: :uuid, null: false, foreign_key: { to_table: :task_spaces, on_delete: :cascade }
      t.integer :target, null: false, default: 0
      t.string :name, null: false, limit: 80
      t.integer :field_type, null: false
      t.jsonb :options, null: false, default: []
      t.integer :position, null: false, default: 0
      t.timestamps
    end
    add_index :task_field_definitions, %i[space_id target position]

    create_table :task_projects, id: :uuid do |t|
      t.references :space, type: :uuid, null: false, foreign_key: { to_table: :task_spaces }
      t.string :name, null: false, limit: 255
      t.string :icon, limit: 64
      t.references :status, type: :uuid, null: false, foreign_key: { to_table: :task_statuses }
      t.integer :status_category, null: false, default: 0
      t.references :priority, type: :uuid, foreign_key: { to_table: :task_priorities, on_delete: :nullify }
      t.references :owner, type: :uuid, foreign_key: { to_table: :users, on_delete: :nullify }
      t.uuid :created_by_id
      t.date :start_date
      t.date :due_date
      t.jsonb :body
      t.text :body_text
      t.jsonb :custom_fields, null: false, default: {}
      t.integer :position, null: false, default: 0
      t.integer :lock_version, null: false, default: 0
      t.datetime :archived_at
      t.timestamps
    end
    add_index :task_projects, :custom_fields, using: :gin, opclass: :jsonb_path_ops

    create_table :task_project_members, id: :uuid do |t|
      t.references :project, type: :uuid, null: false, foreign_key: { to_table: :task_projects, on_delete: :cascade }
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
    end
    add_index :task_project_members, %i[project_id user_id], unique: true

    create_table :task_views, id: :uuid do |t|
      t.references :space, type: :uuid, foreign_key: { to_table: :task_spaces, on_delete: :cascade }
      t.references :project, type: :uuid, foreign_key: { to_table: :task_projects, on_delete: :cascade }
      t.references :owner, type: :uuid, foreign_key: { to_table: :users, on_delete: :cascade }
      t.string :name, null: false, limit: 80
      t.integer :view_type, null: false, default: 0
      t.boolean :shared, null: false, default: false
      t.boolean :is_default, null: false, default: false
      t.jsonb :config, null: false, default: {}
      t.integer :position, null: false, default: 0
      t.timestamps
    end

    create_table :task_templates, id: :uuid do |t|
      t.references :space, type: :uuid, null: false, foreign_key: { to_table: :task_spaces, on_delete: :cascade }
      t.integer :kind, null: false, default: 0
      t.string :name, null: false, limit: 120
      t.text :description
      t.jsonb :payload, null: false, default: {}
      t.boolean :is_default, null: false, default: false
      t.uuid :created_by_id
      t.timestamps
    end
    add_index :task_templates, %i[space_id kind]
  end
end

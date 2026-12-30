# frozen_string_literal: true

require Rails.root.join('spec/support/sales_fixtures')

# Helpers dos specs de gestão de tarefas (change gestao-tarefas-projetos).
module TasksHelpers
  # GlobalConfig fica no Redis (fora do rollback do spec): limpar sempre.
  def enable_tasks!
    GlobalConfig.set(Tasks::Feature::CONFIG_KEY, true)
  end

  def disable_tasks!
    GlobalConfig.set(Tasks::Feature::CONFIG_KEY, false)
  end

  def clear_tasks_flag!
    $alfred.with { |conn| conn.del("#{GlobalConfig::VERSION}:#{GlobalConfig::KEY_PREFIX}:#{Tasks::Feature::CONFIG_KEY}") }
  end

  def admin_headers(user)
    auth_headers_for(user, role: 'administrator')
  end

  def create_space(name = "Espaço #{SecureRandom.hex(2)}", prefix: nil, visibility: :open, **attrs)
    prefix ||= ('A'..'Z').to_a.sample(4).join
    space = Tasks::Space.create!(name: name, prefix: prefix, visibility: visibility, **attrs)
    space.seed_defaults!
    space
  end

  def status_named(space, name, scope: :task)
    space.statuses.find_by!(name: name, scope: scope)
  end

  def create_task(space:, title: "Tarefa #{SecureRandom.hex(2)}", creator: nil, **attrs)
    assignees = attrs.delete(:assignees)
    task = Task.create!(space: space, title: title, created_by: creator || User.first || create_user, **attrs)
    Array(assignees).each { |u| task.assignments.create!(user: u) }
    task
  end

  def body_with(text, mentions: [])
    content = [{ 'type' => 'text', 'text' => text }]
    mentions.each { |u| content << { 'type' => 'mention', 'attrs' => { 'id' => u.id, 'label' => u.name } } }
    { 'type' => 'doc', 'content' => [{ 'type' => 'paragraph', 'content' => content }] }
  end
end

RSpec.shared_context 'with tasks enabled' do
  include SalesFixtures
  include SalesAuthHelpers
  include TasksHelpers

  around { |example| with_auth_env { example.run } }

  before do
    clear_tasks_flag!
    enable_tasks!
  end

  after { clear_tasks_flag! }

  let!(:admin) { create_user('Admin') }
  let!(:agent) { create_user('Agente') }
  let!(:other) { create_user('Outra') }
end

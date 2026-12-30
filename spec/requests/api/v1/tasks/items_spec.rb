# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'
require Rails.root.join('spec/support/tasks_helpers')

RSpec.describe 'Api::V1::Tasks items', type: :request do
  include_context 'with tasks enabled'

  let(:space) { create_space('Tech', prefix: 'TECH') }

  def create_via_api(attrs = nil, user: admin, **kw)
    attrs = (attrs || {}).merge(kw)
    post '/api/v1/tasks/items', params: { task: { space_id: space.id }.merge(attrs) },
                                headers: user == admin ? admin_headers(user) : auth_headers_for(user), as: :json
  end

  it 'cria tarefa mínima no status padrão com número sequencial e criador seguidor' do
    create_via_api(title: 'Revisar mix')
    expect(response).to have_http_status(:created)
    data = json_data
    expect(data['reference']).to eq('TECH-1')
    expect(data['status']['name']).to eq('A fazer')
    expect(data['followers'].map { |f| f['id'] }).to eq([admin.id])
    create_via_api(title: 'Segunda')
    expect(json_data['reference']).to eq('TECH-2')
  end

  it 'recusa projeto de outro espaço e entrega antes do início' do
    other_space = create_space('Outro')
    project = other_space.projects.create!(name: 'P')
    create_via_api(title: 'X', project_id: project.id)
    expect(response).to have_http_status(:unprocessable_entity)
    create_via_api(title: 'X', start_date: 2.days.from_now.iso8601, due_date: 1.day.from_now.iso8601)
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'atribui vários responsáveis, que viram seguidores e são notificados' do
    create_via_api(title: 'Mixar', assignee_ids: [agent.id, other.id])
    task = Task.find(json_data['id'])
    expect(task.assignee_ids).to contain_exactly(agent.id, other.id)
    expect(task.follower_ids).to include(agent.id, other.id)
    expect(Notification.where(primary_actor: task, notification_type: 'pipeline_task_assigned').pluck(:user_id))
      .to contain_exactly(agent.id, other.id)
  end

  it 'recusa responsável sem acesso a espaço privado' do
    priv = create_space('Diretoria', visibility: :private)
    post '/api/v1/tasks/items', params: { task: { space_id: priv.id, title: 'X', assignee_ids: [agent.id] } },
                                headers: admin_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'registra e limpa a conclusão; atraso é calculado' do
    task = create_task(space: space, creator: admin, due_date: 1.day.ago)
    get "/api/v1/tasks/items/#{task.id}", headers: admin_headers(admin)
    expect(json_data['overdue']).to be(true)
    done = status_named(space, 'Concluída')
    patch "/api/v1/tasks/items/#{task.id}", params: { task: { status_id: done.id } }, headers: admin_headers(admin), as: :json
    expect(task.reload.completed_at).to be_present
    patch "/api/v1/tasks/items/#{task.id}", params: { task: { status_id: status_named(space, 'Em andamento').id } },
                                            headers: admin_headers(admin), as: :json
    expect(task.reload.completed_at).to be_nil
  end

  describe 'subtarefas' do
    it 'concluir mãe com filhas abertas exige confirmação e conclui as abertas' do
      mother = create_task(space: space, creator: admin)
      kids = Array.new(2) { create_task(space: space, creator: admin, parent_task: mother) }
      post "/api/v1/tasks/items/#{mother.id}/complete", headers: admin_headers(admin)
      expect(response).to have_http_status(:unprocessable_entity)
      post "/api/v1/tasks/items/#{mother.id}/complete", params: { confirm: 'true' }, headers: admin_headers(admin)
      expect(response).to have_http_status(:ok)
      expect(kids.map { |k| k.reload.status_category }.uniq).to eq(['done'])
    end

    it 'limita a 5 níveis e aceita entrega da filha depois da mãe com aviso' do
      parent = create_task(space: space, creator: admin, due_date: 1.day.from_now)
      4.times { parent = create_task(space: space, creator: admin, parent_task: parent) }
      expect { create_task(space: space, creator: admin, parent_task: parent) }.to raise_error(ActiveRecord::RecordInvalid)

      root = create_task(space: space, creator: admin, due_date: 1.day.from_now)
      child = create_task(space: space, creator: admin, parent_task: root, due_date: 3.days.from_now)
      get "/api/v1/tasks/items/#{child.id}", headers: admin_headers(admin)
      expect(json_data['due_after_parent']).to be(true)
    end

    it 'promover subtarefa mantém número' do
      root = create_task(space: space, creator: admin)
      child = create_task(space: space, creator: admin, parent_task: root)
      post "/api/v1/tasks/items/#{child.id}/move", params: { parent_task_id: nil }, headers: admin_headers(admin), as: :json
      expect(response).to have_http_status(:ok)
      expect(child.reload.parent_task_id).to be_nil
      expect(json_data['number']).to eq(child.number)
    end
  end

  describe 'dependências' do
    it 'recusa ciclo e avisa quando libera' do
      a, b, c = Array.new(3) { create_task(space: space, creator: admin) }
      post "/api/v1/tasks/items/#{a.id}/dependencies", params: { blocker_id: b.id }, headers: admin_headers(admin), as: :json
      post "/api/v1/tasks/items/#{b.id}/dependencies", params: { blocker_id: c.id }, headers: admin_headers(admin), as: :json
      post "/api/v1/tasks/items/#{c.id}/dependencies", params: { blocker_id: a.id }, headers: admin_headers(admin), as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      a.assignments.create!(user: agent)
      get "/api/v1/tasks/items/#{a.id}", headers: admin_headers(admin)
      expect(json_data['blocked']).to be(true)
      Current.user = admin
      b.complete!(admin)
      Tasks::Notifier.status_changed(b.reload, admin)
      expect(Notification.where(user: agent, notification_type: 'task_unblocked', primary_actor: a)).to exist
    end
  end

  describe 'mover de espaço' do
    it 'exige confirmação para descartar campos e dá novo ID' do
      field = space.field_definitions.create!(name: 'Função', field_type: :select, options: [{ name: 'Gravação' }])
      task = create_task(space: space, creator: admin, custom_fields: { field.id => field.options.first['id'] })
      dest = create_space('Produção', prefix: 'PROD')
      patch "/api/v1/tasks/items/#{task.id}", params: { task: { space_id: dest.id } }, headers: admin_headers(admin), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      patch "/api/v1/tasks/items/#{task.id}", params: { task: { space_id: dest.id, confirm_discard_fields: true } },
                                              headers: admin_headers(admin), as: :json
      expect(response).to have_http_status(:ok)
      expect(json_data['reference']).to eq('PROD-1')
      expect(json_data['custom_fields']).to eq({})
      expect(task.activities.pluck(:action)).to include('moved_space')
    end
  end

  describe 'convidado' do
    it 'só vê as tarefas em que participa e não cria' do
      space.memberships.create!(user: agent, role: :guest)
      mine = create_task(space: space, creator: admin, assignees: [agent])
      create_task(space: space, creator: admin)
      get '/api/v1/tasks/items', params: { space_id: space.id }, headers: auth_headers_for(agent)
      expect(json_data.map { |t| t['id'] }).to eq([mine.id])
      create_via_api({ title: 'Nova' }, user: agent)
      expect(response).to have_http_status(:forbidden)
      patch "/api/v1/tasks/items/#{mine.id}", params: { task: { status_id: status_named(space, 'Em andamento').id, title: 'X' } },
                                              headers: auth_headers_for(agent), as: :json
      expect(response).to have_http_status(:ok)
      expect(mine.reload.title).not_to eq('X')
      expect(mine.status.name).to eq('Em andamento')
    end
  end

  describe 'filtros' do
    it 'combina responsável = eu, grupo e campo de seleção múltipla' do
      field = space.field_definitions.create!(name: 'Função', field_type: :multi_select, options: [{ name: 'Gravação' }, { name: 'Arte' }])
      rec = field.options.first['id']
      hit = create_task(space: space, creator: admin, assignees: [admin], status: status_named(space, 'Em andamento'),
                        custom_fields: { field.id => [rec] })
      create_task(space: space, creator: admin, assignees: [admin], custom_fields: { field.id => [rec] })
      create_task(space: space, creator: admin, status: status_named(space, 'Em andamento'))
      filters = [{ field: 'assignee', op: 'in', value: ['me'] }, { field: 'status_category', value: ['in_progress'] },
                 { field: "cf:#{field.id}", op: 'contains', value: [rec] }]
      get '/api/v1/tasks/items', params: { space_id: space.id, filters: filters.to_json }, headers: admin_headers(admin)
      expect(json_data.map { |t| t['id'] }).to eq([hit.id])
    end

    it 'busca por referência' do
      task = create_task(space: space, creator: admin, title: 'Algo')
      get '/api/v1/tasks/search', params: { q: "TECH-#{task.number}" }, headers: admin_headers(admin)
      expect(json_data['tasks'].first['id']).to eq(task.id)
    end
  end

  it 'conflito de versão devolve 409' do
    task = create_task(space: space, creator: admin)
    patch "/api/v1/tasks/items/#{task.id}", params: { task: { title: 'A', lock_version: task.lock_version + 5 } },
                                            headers: admin_headers(admin), as: :json
    expect(response).to have_http_status(:conflict)
  end

  it 'edição em lote registra histórico em cada tarefa' do
    tasks = Array.new(3) { create_task(space: space, creator: admin) }
    high = space.priorities.find_by!(key: 'high')
    post '/api/v1/tasks/items/bulk', params: { ids: tasks.map(&:id), changes: { priority_id: high.id } },
                                     headers: admin_headers(admin), as: :json
    expect(json_data['updated'].size).to eq(3)
    expect(tasks.map { |t| t.reload.priority_id }.uniq).to eq([high.id])
    expect(tasks.first.activities.where(action: 'updated')).to exist
  end

  it 'excluir com subtarefas exige confirmação' do
    root = create_task(space: space, creator: admin)
    create_task(space: space, creator: admin, parent_task: root)
    delete "/api/v1/tasks/items/#{root.id}", headers: admin_headers(admin)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(JSON.parse(response.body).dig('error', 'details', 'subtask_count')).to eq(1)
    delete "/api/v1/tasks/items/#{root.id}", params: { confirm: 'true' }, headers: admin_headers(admin)
    expect(Task.where(id: root.id)).not_to exist
  end
end

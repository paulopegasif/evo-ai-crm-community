# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'
require Rails.root.join('spec/support/tasks_helpers')

RSpec.describe 'Api::V1::Tasks visões, projetos e minhas tarefas', type: :request do
  include_context 'with tasks enabled'

  let(:space) { create_space('Tech', prefix: 'TECH') }

  it 'visão pessoal de outro responde 404; compartilhada aparece para todos' do
    personal = space.views.create!(name: 'Minha', owner: admin, shared: false)
    space.views.create!(name: 'Sprint atual', owner: admin, shared: true, config: { 'filters' => [] })
    get "/api/v1/tasks/spaces/#{space.id}/views", headers: auth_headers_for(agent)
    expect(json_data.map { |v| v['name'] }).to include('Sprint atual', 'Todas as tarefas')
    expect(json_data.map { |v| v['name'] }).not_to include('Minha')
    patch "/api/v1/tasks/spaces/#{space.id}/views/#{personal.id}", params: { view: { name: 'X' } },
                                                                    headers: auth_headers_for(agent), as: :json
    expect(response).to have_http_status(:not_found)
  end

  it 'minhas tarefas junta card do Comercial e projeto, agrupadas por prazo' do
    pipeline, stages = create_sales_pipeline(user: admin)
    card = PipelineItem.create!(pipeline: pipeline, pipeline_stage: stages[:new], contact: create_contact)
    card_task = Task.create!(pipeline_item: card, title: 'Ligar', created_by: admin, due_date: Time.current.end_of_day,
                             assignees: [agent])
    proj_task = create_task(space: space, creator: admin, assignees: [agent], due_date: Time.current.end_of_day)
    create_task(space: space, creator: admin, assignees: [agent], due_date: 2.days.ago)
    create_task(space: space, creator: admin, assignees: [agent])
    get '/api/v1/tasks/my', headers: auth_headers_for(agent)
    groups = json_data.group_by { |t| t['group'] }.transform_values { |ts| ts.map { |t| t['id'] } }
    expect(groups['today']).to contain_exactly(card_task.id, proj_task.id)
    expect(groups['overdue'].size).to eq(1)
    expect(groups['no_date'].size).to eq(1)
    expect(json_data.find { |t| t['id'] == card_task.id }['reference']).to start_with('COM-')
  end

  it 'indicadores do projeto: progresso ignora canceladas; saúde em risco e atrasado' do
    project = space.projects.create!(name: 'Single', due_date: Date.current + 5)
    done = status_named(space, 'Concluída')
    cancelled = status_named(space, 'Cancelada')
    6.times { create_task(space: space, creator: admin, project: project, status: done) }
    2.times { create_task(space: space, creator: admin, project: project, status: cancelled) }
    2.times { create_task(space: space, creator: admin, project: project) }
    get "/api/v1/tasks/projects/#{project.id}", headers: admin_headers(admin)
    expect(json_data['stats']).to include('progress' => 75, 'cancelled' => 2, 'open' => 2)
    expect(json_data['stats']['health']).to eq('on_track')

    project.update!(due_date: Date.current - 1)
    get "/api/v1/tasks/projects/#{project.id}", headers: admin_headers(admin)
    expect(json_data['stats']).to include('health' => 'late', 'days_until_due' => -1)

    p2 = space.projects.create!(name: 'EP', due_date: Date.current + 5)
    create_task(space: space, creator: admin, project: p2, status: done)
    3.times { create_task(space: space, creator: admin, project: p2) }
    get "/api/v1/tasks/projects/#{p2.id}", headers: admin_headers(admin)
    expect(json_data['stats']['health']).to eq('at_risk')
  end

  it 'mover tarefa de projeto leva as subtarefas' do
    p1 = space.projects.create!(name: 'A')
    p2 = space.projects.create!(name: 'B')
    root = create_task(space: space, creator: admin, project: p1)
    kids = Array.new(3) { create_task(space: space, creator: admin, parent_task: root) }
    post "/api/v1/tasks/items/#{root.id}/move", params: { project_id: p2.id }, headers: admin_headers(admin), as: :json
    expect(kids.map { |k| k.reload.project_id }.uniq).to eq([p2.id])
  end

  it 'painel da equipe traz carga por pessoa' do
    create_task(space: space, creator: admin, assignees: [agent], due_date: 1.day.ago, estimate_hours: 3)
    create_task(space: space, creator: admin, assignees: [agent], estimate_hours: 2)
    get "/api/v1/tasks/spaces/#{space.id}/dashboard", headers: admin_headers(admin)
    row = json_data['workload'].find { |r| r.dig('user', 'id') == agent.id }
    expect(row).to include('open' => 2, 'overdue' => 1, 'open_estimate_hours' => 5.0)
    expect(json_data['totals']).to include('open' => 2, 'overdue' => 1)
  end

  it 'template de projeto cria tarefas com datas relativas e dependência; tudo ou nada' do
    template = space.templates.create!(kind: :project, name: 'Single', payload: {
      'project' => { 'duration_days' => 30 },
      'tasks' => [
        { 'key' => 'gravacao', 'title' => 'Gravação', 'due_in_days' => 7 },
        { 'key' => 'mix', 'title' => 'Mix/Master', 'due_in_days' => 14, 'blocked_by' => ['gravacao'],
          'subtasks' => [{ 'title' => 'Mix' }, { 'title' => 'Master' }] }
      ]
    })
    post "/api/v1/tasks/spaces/#{space.id}/templates/#{template.id}/instantiate",
         params: { overrides: { name: 'Single B', start_date: '2027-04-01' } }, headers: admin_headers(admin), as: :json
    expect(response).to have_http_status(:created)
    project = Tasks::Project.find(json_data['id'])
    expect(project.due_date).to eq(Date.new(2027, 5, 1))
    mix = project.tasks.find_by!(title: 'Mix/Master')
    expect(mix.due_date.to_date).to eq(Date.new(2027, 4, 15))
    expect(mix.blockers.map(&:title)).to eq(['Gravação'])
    expect(mix.subtasks.count).to eq(2)

    bad = space.templates.create!(kind: :project, name: 'Ruim', payload: { 'tasks' => [{ 'title' => 'ok' }, { 'title' => 'x' * 300 }] })
    expect do
      post "/api/v1/tasks/spaces/#{space.id}/templates/#{bad.id}/instantiate", headers: admin_headers(admin), as: :json
    end.not_to change(Tasks::Project, :count)
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'template de tarefa omite responsável sem acesso e avisa' do
    priv = create_space('Privado', visibility: :private)
    template = priv.templates.create!(kind: :task, name: 'Vídeo', payload: { 'task' => { 'assignee_ids' => [agent.id],
                                                                                          'due_in_days' => 7,
                                                                                          'subtasks' => [{ 'title' => 'Roteiro' }] } })
    post "/api/v1/tasks/spaces/#{priv.id}/templates/#{template.id}/instantiate", headers: admin_headers(admin), as: :json
    expect(response).to have_http_status(:created)
    expect(JSON.parse(response.body).dig('meta', 'warnings').first['code']).to eq('assignee_without_access')
    task = Task.find(json_data['id'])
    expect(task.assignees).to be_empty
    expect(task.subtasks.count).to eq(1)
    expect(task.template_id).to eq(template.id)
  end
end

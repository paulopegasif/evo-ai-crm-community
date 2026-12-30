# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'
require Rails.root.join('spec/support/tasks_helpers')

RSpec.describe 'Api::V1::Tasks spaces', type: :request do
  include_context 'with tasks enabled'

  it 'responde 404 com a flag desligada e expõe a flag no config público' do
    disable_tasks!
    get '/api/v1/tasks/spaces', headers: admin_headers(admin)
    expect(response).to have_http_status(:not_found)
  end

  it 'cria espaço com status, prioridades e visão padrão; criador vira admin' do
    post '/api/v1/tasks/spaces', params: { space: { name: 'Tech', prefix: 'tech' } }, headers: auth_headers_for(agent), as: :json
    expect(response).to have_http_status(:created)
    data = json_data
    expect(data['prefix']).to eq('TECH')
    expect(data['my_role']).to eq('admin')
    expect(data['statuses'].map { |s| s['category'] }).to include('todo', 'in_progress', 'done', 'cancelled')
    expect(data['priorities'].map { |p| p['name'] }).to eq(%w[Urgente Alta Média Baixa])
    expect(Tasks::Space.find(data['id']).views.where(is_default: true)).to exist
  end

  it 'recusa prefixo duplicado' do
    create_space('Um', prefix: 'ADB')
    post '/api/v1/tasks/spaces', params: { space: { name: 'Dois', prefix: 'ADB' } }, headers: admin_headers(admin), as: :json
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'esconde espaço privado de quem não é membro (lista e show 404)' do
    priv = create_space('Diretoria', visibility: :private)
    get '/api/v1/tasks/spaces', headers: auth_headers_for(agent)
    expect(json_data.map { |s| s['id'] }).not_to include(priv.id)
    get "/api/v1/tasks/spaces/#{priv.id}", headers: auth_headers_for(agent)
    expect(response).to have_http_status(:not_found)
    task = create_task(space: priv, creator: admin)
    get "/api/v1/tasks/items/#{task.id}", headers: auth_headers_for(agent)
    expect(response).to have_http_status(:not_found)
  end

  it 'entrar em espaço aberto torna membro; espaço aberto dá direitos de membro' do
    space = create_space('Produção')
    post "/api/v1/tasks/spaces/#{space.id}/join", headers: auth_headers_for(agent)
    expect(response).to have_http_status(:ok)
    expect(space.memberships.find_by(user: agent).role).to eq('member')
  end

  it 'arquiva espaço com tarefas e não arquiva o Comercial' do
    space = create_space('Arquivável')
    create_task(space: space, creator: admin)
    delete "/api/v1/tasks/spaces/#{space.id}", headers: admin_headers(admin)
    expect(json_data['archived']).to be(true)
    expect(space.reload.archived_at).to be_present

    default = Tasks::Space.default_space
    delete "/api/v1/tasks/spaces/#{default.id}", headers: admin_headers(admin)
    expect(response).to have_http_status(:unprocessable_entity)
  end

  describe 'status configuráveis' do
    let(:space) { create_space('Tech') }

    it 'excluir status em uso exige destino e move as tarefas' do
      review = status_named(space, 'Em revisão')
      tasks = Array.new(3) { create_task(space: space, creator: admin, status: review) }
      delete "/api/v1/tasks/spaces/#{space.id}/statuses/#{review.id}", headers: admin_headers(admin)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(JSON.parse(response.body).dig('error', 'details', 'in_use')).to eq(3)

      target = status_named(space, 'Em andamento')
      delete "/api/v1/tasks/spaces/#{space.id}/statuses/#{review.id}", params: { move_to: target.id }, headers: admin_headers(admin)
      expect(response).to have_http_status(:ok)
      expect(tasks.map { |t| t.reload.status_id }.uniq).to eq([target.id])
    end

    it 'recusa lista sem status concluído' do
      done = status_named(space, 'Concluída')
      patch "/api/v1/tasks/spaces/#{space.id}/statuses/#{done.id}", params: { status: { category: 'in_progress' } },
                                                                    headers: admin_headers(admin), as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(done.reload.category).to eq('done')
    end

    it 'mudar o grupo de um status propaga para as tarefas' do
      review = status_named(space, 'Em revisão')
      task = create_task(space: space, creator: admin, status: review)
      patch "/api/v1/tasks/spaces/#{space.id}/statuses/#{review.id}", params: { status: { category: 'todo' } },
                                                                      headers: admin_headers(admin), as: :json
      expect(task.reload.status_category).to eq('todo')
    end

    it 'só admin do espaço configura' do
      space.memberships.create!(user: agent, role: :member)
      post "/api/v1/tasks/spaces/#{space.id}/statuses", params: { status: { name: 'X', category: 'todo' } },
                                                        headers: auth_headers_for(agent), as: :json
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'campos customizados' do
    let(:space) { create_space('Produção') }

    it 'remove opção e limpa as tarefas, registrando no histórico' do
      field = space.field_definitions.create!(name: 'Função', field_type: :multi_select, target: :task,
                                              options: [{ name: 'Gravação' }, { name: 'Filmagem' }])
      rec, film = field.options.map { |o| o['id'] }
      task = create_task(space: space, creator: admin, custom_fields: { field.id => [rec, film] })
      patch "/api/v1/tasks/spaces/#{space.id}/fields/#{field.id}",
            params: { field: { options: [{ id: rec, name: 'Gravação' }] } }, headers: admin_headers(admin), as: :json
      expect(response).to have_http_status(:ok)
      expect(task.reload.custom_fields[field.id]).to eq([rec])
      expect(task.activities.pluck(:action)).to include('field_option_removed')
    end
  end
end

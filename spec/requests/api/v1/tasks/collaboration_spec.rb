# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'
require Rails.root.join('spec/support/tasks_helpers')

RSpec.describe 'Api::V1::Tasks colaboração', type: :request do
  include_context 'with tasks enabled'

  let(:space) { create_space('Produção', prefix: 'PROD') }
  let(:task) { create_task(space: space, creator: admin) }

  it 'sanitiza o corpo (script e link javascript) e mantém checklist' do
    body = { 'type' => 'doc', 'content' => [
      { 'type' => 'task_list', 'content' => [
        { 'type' => 'task_item', 'attrs' => { 'checked' => true, 'onclick' => 'x' },
          'content' => [{ 'type' => 'paragraph', 'content' => [{ 'type' => 'text', 'text' => 'feito' }] }] },
        { 'type' => 'task_item', 'attrs' => { 'checked' => false },
          'content' => [{ 'type' => 'paragraph', 'content' => [{ 'type' => 'text', 'text' => 'aberto' }] }] }
      ] },
      { 'type' => 'script', 'content' => [{ 'type' => 'text', 'text' => 'alert(1)' }] },
      { 'type' => 'paragraph', 'content' => [{ 'type' => 'text', 'text' => 'clique',
                                               'marks' => [{ 'type' => 'link', 'attrs' => { 'href' => 'javascript:alert(1)' } }] }] }
    ] }
    patch "/api/v1/tasks/items/#{task.id}", params: { task: { body: body } }, headers: admin_headers(admin), as: :json
    saved = task.reload.body
    expect(saved.to_json).not_to include('script', 'javascript', 'onclick')
    expect(saved['content'].first['content'].map { |i| i['attrs']['checked'] }).to eq([true, false])
    expect(task.body_text).to include('feito', 'aberto', 'clique')
  end

  it 'menção em comentário notifica uma vez e torna seguidor; respostas notificam o autor' do
    post "/api/v1/tasks/items/#{task.id}/comments", params: { body: body_with('pode revisar? ', mentions: [agent]) },
                                                      headers: admin_headers(admin), as: :json
    expect(response).to have_http_status(:created)
    comment = Tasks::Comment.find(json_data['id'])
    expect(task.reload.follower_ids).to include(agent.id)
    expect(Notification.where(user: agent, notification_type: 'task_mentioned').count).to eq(1)

    patch "/api/v1/tasks/items/#{task.id}/comments/#{comment.id}", params: { body: body_with('editado ', mentions: [agent]) },
                                                                    headers: admin_headers(admin), as: :json
    expect(Notification.where(user: agent, notification_type: 'task_mentioned').count).to eq(1)

    own_before = Notification.where(user: agent, notification_type: 'task_commented').count
    post "/api/v1/tasks/items/#{task.id}/comments", params: { parent_id: comment.id, body: body_with('ok') },
                                                      headers: auth_headers_for(agent), as: :json
    expect(Notification.where(user: admin, notification_type: 'task_commented')).to exist
    expect(Notification.where(user: agent, notification_type: 'task_commented').count).to eq(own_before)
  end

  it 'não deixa editar comentário alheio e marca exclusão como removido' do
    comment = task.comments.create!(author: admin, body: body_with('meu'))
    patch "/api/v1/tasks/items/#{task.id}/comments/#{comment.id}", params: { body: body_with('x') },
                                                                    headers: auth_headers_for(agent), as: :json
    expect(response).to have_http_status(:forbidden)
    delete "/api/v1/tasks/items/#{task.id}/comments/#{comment.id}", headers: admin_headers(admin)
    expect(json_data['deleted']).to be(true)
    expect(json_data['body']).to be_nil
  end

  it 'histórico registra mudança de status com de/para' do
    patch "/api/v1/tasks/items/#{task.id}", params: { task: { status_id: status_named(space, 'Em revisão').id } },
                                            headers: admin_headers(admin), as: :json
    get "/api/v1/tasks/items/#{task.id}/activities", headers: admin_headers(admin)
    change = json_data.find { |a| a['action'] == 'updated' }['changes']['status_id']
    expect([change['from']['name'], change['to']['name']]).to eq(['A fazer', 'Em revisão'])
  end

  it 'seguidores são notificados da mudança de status, menos o autor' do
    task.follow!(agent)
    Current.user = admin
    task.update!(status: status_named(space, 'Em revisão'), actor: admin)
    Tasks::Notifier.status_changed(task, admin)
    expect(Notification.where(user: agent, notification_type: 'task_status_changed')).to exist
    expect(Notification.where(user: admin, notification_type: 'task_status_changed')).not_to exist
  end

  it 'anexo acima de 40 MB é recusado' do
    big = Rack::Test::UploadedFile.new(StringIO.new('x'), 'application/octet-stream', original_filename: 'big.bin')
    allow(big).to receive(:size).and_return(60.megabytes)
    allow_any_instance_of(ActionDispatch::Http::UploadedFile).to receive(:size).and_return(60.megabytes)
    post "/api/v1/tasks/items/#{task.id}/attachments", params: { files: [Rack::Test::UploadedFile.new(StringIO.new('x'), 'text/plain', original_filename: 'big.txt')] },
                                                         headers: admin_headers(admin)
    expect(response).to have_http_status(:unprocessable_entity)
  end
end

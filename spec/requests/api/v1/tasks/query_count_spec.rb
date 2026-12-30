# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'
require Rails.root.join('spec/support/tasks_helpers')

# D10: a listagem não pode crescer em consultas com o número de tarefas (sem N+1).
RSpec.describe 'Api::V1::Tasks listagem sem N+1', type: :request do
  include_context 'with tasks enabled'

  let(:space) { create_space('Tech') }

  def count_queries
    count = 0
    cb = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached] }
    ActiveSupport::Notifications.subscribed(cb, 'sql.active_record') { yield }
    count
  end

  def seed(n)
    n.times do
      t = create_task(space: space, creator: admin, assignees: [agent])
      create_task(space: space, creator: admin, parent_task: t)
      t.comments.create!(author: admin, body: body_with('oi'))
    end
  end

  it 'mesmo número de consultas para 3 e para 15 tarefas' do
    headers = admin_headers(admin)
    seed(3)
    small = count_queries { get '/api/v1/tasks/items', params: { space_id: space.id }, headers: headers }
    seed(12)
    large = count_queries { get '/api/v1/tasks/items', params: { space_id: space.id }, headers: headers }
    expect(json_data.size).to eq(15)
    expect(large).to be <= small + 1
  end
end

# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('spec/support/tasks_helpers')

RSpec.describe 'Tarefas de card de pipeline' do
  include SalesFixtures
  include TasksHelpers

  let(:admin) { create_user('Admin') }

  def card
    @card ||= begin
      pipeline, stages = create_sales_pipeline(user: admin)
      PipelineItem.create!(pipeline: pipeline, pipeline_stage: stages[:new], contact: create_contact)
    end
  end

  it 'nasce no Comercial e conta no card por grupo' do
    open_task = Task.create!(pipeline_item: card, title: 'Ligar', created_by: admin, due_date: 1.day.from_now)
    Task.create!(pipeline_item: card, title: 'Atrasada', created_by: admin, due_date: 1.day.ago)
    expect(open_task.space).to eq(Tasks::Space.default_space)
    counts = PipelineItemSerializer.task_counts_for([card])[card.id]
    expect(counts).to include(pending: 1, overdue: 1, total: 2)
  end

  it 'excluir card exclui as do Comercial e só desvincula as de outros espaços' do
    com = Task.create!(pipeline_item: card, title: 'Do card', created_by: admin)
    other = create_task(space: create_space('Produção'), creator: admin, pipeline_item: card)
    card.destroy!
    expect(Task.where(id: com.id)).not_to exist
    expect(other.reload.pipeline_item_id).to be_nil
  end

  it 'JSON legado mantém status overdue calculado e prioridade pela key' do
    task = Task.create!(pipeline_item: card, title: 'X', created_by: admin, due_date: 1.day.ago,
                        priority: Tasks::Space.default_space.priorities.find_by!(key: 'urgent'))
    json = PipelineTaskSerializer.serialize(task)
    expect(json).to include(status: 'overdue', priority: 'urgent', overdue: true)
  end
end

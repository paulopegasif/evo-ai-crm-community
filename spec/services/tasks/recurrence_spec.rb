# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('spec/support/tasks_helpers')

RSpec.describe 'Tasks recorrência' do
  include SalesFixtures
  include TasksHelpers

  let(:admin) { create_user('Admin') }
  let(:space) { create_space('Rotina') }

  it 'semanal: concluída na terça cria a próxima na segunda seguinte' do
    task = create_task(space: space, creator: admin, title: 'Relatório semanal', due_date: Time.zone.local(2027, 3, 1, 18),
                       recurrence: { 'freq' => 'weekly', 'by_weekday' => [1] }, assignees: [admin])
    task.update!(status: space.default_status_for_category(:done))
    Tasks::RecurrenceJob.perform_now(task.id)
    nxt = Task.find_by!(recurrence_source_id: task.id)
    expect(nxt.due_date.to_date).to eq(Date.new(2027, 3, 8))
    expect(nxt.status_category).to eq('todo')
    expect(nxt.assignee_ids).to eq([admin.id])
    expect { Tasks::RecurrenceJob.perform_now(task.id) }.not_to change(Task, :count)
  end

  it 'respeita a data final e também cria ao cancelar' do
    task = create_task(space: space, creator: admin, due_date: Time.zone.local(2027, 3, 30, 12),
                       recurrence: { 'freq' => 'daily', 'until' => '2027-03-31' })
    task.update!(status: space.default_status_for_category(:cancelled))
    Tasks::RecurrenceJob.perform_now(task.id)
    nxt = Task.find_by!(recurrence_source_id: task.id)
    expect(nxt.due_date.to_date).to eq(Date.new(2027, 3, 31))
    nxt.update!(status: space.default_status_for_category(:done))
    expect { Tasks::RecurrenceJob.perform_now(nxt.id) }.not_to change(Task, :count)
  end

  it 'não cria ocorrência para tarefa aberta' do
    task = create_task(space: space, creator: admin, due_date: 2.days.ago, recurrence: { 'freq' => 'daily' })
    expect { Tasks::RecurrenceJob.perform_now(task.id) }.not_to change(Task, :count)
  end

  it 'mensal no n-ésimo dia da semana' do
    rule = Tasks::RecurrenceRule.new('freq' => 'monthly', 'by_weekday' => [2], 'by_setpos' => 2)
    expect(rule.next_after(Date.new(2027, 1, 12))).to eq(Date.new(2027, 2, 9))
    last = Tasks::RecurrenceRule.new('freq' => 'monthly', 'by_weekday' => [5], 'by_setpos' => -1)
    expect(last.next_after(Date.new(2027, 1, 29))).to eq(Date.new(2027, 2, 26))
  end
end

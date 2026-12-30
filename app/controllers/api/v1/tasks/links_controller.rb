# frozen_string_literal: true

# Vínculos com registros do CRM (Tasks::LinkRegistry). O card de pipeline usa pipeline_item_id.
class Api::V1::Tasks::LinksController < Api::V1::Tasks::BaseController
  def types
    success_response(data: Tasks::LinkRegistry.entries.map { |e| { type: e.type } })
  end

  def index
    task = find_task!(params[:item_id])
    success_response(data: task.links.includes(:linkable).filter_map { |l| Tasks::Serializer.link(l) })
  end

  def create
    task = find_task!(params[:item_id])
    require_task_edit!(task)
    type = params.require(:linkable_type).to_s
    return unprocessable('tipo de vínculo não permitido') unless Tasks::LinkRegistry.allowed?(type)

    ref = params.require(:linkable_id)
    record = type.constantize.find_by(id: ref) if ref.to_s.match?(/\A\h{8}-/)
    record ||= Conversation.find_by(display_id: ref) if type == 'Conversation' # aceita o número #123
    raise ActiveRecord::RecordNotFound.new('record not found', type) if record.nil?
    link = task.links.find_or_create_by!(linkable: record) { |l| l.created_by = Current.user }
    Tasks::ActivityRecorder.record(task, Current.user, 'link_added', { 'type' => type, 'label' => Tasks::LinkRegistry.label_for(record) })
    success_response(data: Tasks::Serializer.link(link), status: :created)
  end

  def destroy
    task = find_task!(params[:item_id])
    require_task_edit!(task)
    link = task.links.find(params[:id])
    link.destroy!
    Tasks::ActivityRecorder.record(task, Current.user, 'link_removed', { 'type' => link.linkable_type })
    success_response(data: { deleted: true })
  end
end

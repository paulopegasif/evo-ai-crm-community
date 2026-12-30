# frozen_string_literal: true

class Api::V1::Tasks::AttachmentsController < Api::V1::Tasks::BaseController
  before_action :load_task

  def index
    success_response(data: @task.files.includes(:blob).map { |f| Tasks::Serializer.attachment(f) })
  end

  def create
    require_task_edit!(@task)
    files = Array(params.require(:files))
    too_big = files.find { |f| f.respond_to?(:size) && f.size > ::Task::MAX_ATTACHMENT_SIZE }
    return unprocessable('arquivo excede o limite de 40 MB') if too_big

    attached = files.map { |f| @task.files.attach(f).last || @task.files.last }
    Tasks::ActivityRecorder.record(@task, Current.user, 'attachment_added',
                                   { 'files' => files.map { |f| f.try(:original_filename) }.compact })
    success_response(data: @task.files.reload.last(attached.size).map { |f| Tasks::Serializer.attachment(f) },
                     status: :created)
  end

  def destroy
    require_task_edit!(@task)
    file = @task.files.find(params[:id])
    name = file.filename.to_s
    file.purge_later
    Tasks::ActivityRecorder.record(@task, Current.user, 'attachment_removed', { 'file' => name })
    success_response(data: { deleted: true })
  end

  private

  def load_task
    @task = find_task!(params[:item_id])
  end
end

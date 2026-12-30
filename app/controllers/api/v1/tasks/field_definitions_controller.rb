# frozen_string_literal: true

# Campos customizados do espaço (D4). Remover campo ou opção limpa os valores e registra histórico.
class Api::V1::Tasks::FieldDefinitionsController < Api::V1::Tasks::BaseController
  before_action :load_space
  before_action -> { require_role!(@space, :admin) }, except: :index

  def index
    success_response(data: @space.field_definitions.map { |f| Tasks::Serializer.field(f) })
  end

  def create
    target = params.dig(:field, :target).presence || 'task'
    field = @space.field_definitions.create!(
      field_params.merge(target: target, position: @space.field_definitions.where(target: target).maximum(:position).to_i + 1)
    )
    success_response(data: Tasks::Serializer.field(field), status: :created)
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  rescue ArgumentError => e
    unprocessable(e.message)
  end

  def update
    field = @space.field_definitions.find(params[:id])
    before_ids = field.option_ids
    Tasks::FieldDefinition.transaction do
      field.update!(field_params.except(:field_type))
      removed = before_ids - field.option_ids
      purge_options!(field, removed) if removed.any?
    end
    success_response(data: Tasks::Serializer.field(field))
  rescue ActiveRecord::RecordInvalid => e
    unprocessable(e.record)
  end

  def destroy
    field = @space.field_definitions.find(params[:id])
    affected = records_with(field).count
    if affected.positive? && params[:confirm] != 'true'
      return unprocessable('os valores deste campo serão apagados', details: { affected: affected, requires_confirmation: true })
    end

    Tasks::FieldDefinition.transaction do
      records_with(field).find_each do |record|
        values = record.custom_fields.except(field.id)
        record.update_columns(custom_fields: values, updated_at: Time.current)
        log(record, field, 'field_removed')
      end
      field.destroy!
    end
    success_response(data: { deleted: true, affected: affected })
  end

  def reorder
    Array(params.require(:ids)).each_with_index { |id, idx| @space.field_definitions.where(id: id).update_all(position: idx) }
    success_response(data: @space.field_definitions.reload.map { |f| Tasks::Serializer.field(f) })
  end

  private

  def load_space
    @space = find_space!(params[:space_id])
  end

  def field_params
    params.require(:field).permit(:name, :field_type, :position, options: %i[id name color])
  end

  def records_with(field)
    model = field.target_task? ? ::Task : Tasks::Project
    model.where(space_id: @space.id).where('custom_fields ? :key', key: field.id)
  end

  def purge_options!(field, removed)
    records_with(field).find_each do |record|
      value = record.custom_fields[field.id]
      new_value = value.is_a?(Array) ? value - removed : (removed.include?(value) ? nil : value)
      next if new_value == value

      values = new_value.blank? ? record.custom_fields.except(field.id) : record.custom_fields.merge(field.id => new_value)
      record.update_columns(custom_fields: values, updated_at: Time.current)
      log(record, field, 'field_option_removed', removed: removed)
    end
  end

  def log(record, field, action, extra = {})
    return unless record.is_a?(::Task)

    Tasks::ActivityRecorder.record(record, Current.user, action, { 'field' => field.name }.merge(extra.stringify_keys))
  end
end

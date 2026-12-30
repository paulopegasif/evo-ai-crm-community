# frozen_string_literal: true

# Acesso às tarefas pelo papel no espaço (D8). Fora do alcance, os controllers respondem 404.
class TaskPolicy < ApplicationPolicy
  def index?
    user.present?
  end

  def show?
    access.can_view_task?(record)
  end

  def create?
    return true if service_authenticated?

    access.at_least?(record.space, :member)
  end

  def update?
    return true if service_authenticated?

    access.can_edit_task?(record)
  end

  # Convidado altera status/comenta, mas não exclui. Membro exclui o que criou; admin do espaço, qualquer.
  def destroy?
    return true if service_authenticated?
    return true if access.at_least?(record.space, :admin)

    access.at_least?(record.space, :member) && record.created_by_id == user.id
  end

  %i[complete? cancel? reopen? move? reorder? follow? unfollow? comment?].each do |m|
    define_method(m) { update? }
  end

  def add_subtask?
    create? && update?
  end

  def statistics?
    index?
  end

  private

  def access
    @access ||= (user_context[:tasks_access] || Tasks::Access.new(user))
  end
end

# frozen_string_literal: true

module Tasks
  # Resolve o papel efetivo de um usuário num espaço (D8):
  # administrador da conta → :admin; membro → papel da linha; espaço aberto e não convidado
  # → :member; senão nil (sem acesso).
  class Access
    ROLE_RANK = { guest: 0, member: 1, admin: 2 }.freeze

    ADMIN_KEYS = Role::ADMIN_ROLE_KEYS

    def self.role_for(user, space)
      new(user).role_for(space)
    end

    # `User#administrator?` reflete o papel da requisição corrente (Current.evo_role_key);
    # para outro usuário (responsável, mencionado) o papel vem de user_roles.
    def self.admin?(user)
      return false if user.blank?
      return user.administrator? if Current.user.present? && Current.user.id == user.id

      UserRole.joins(:role).where(user_id: user.id, roles: { key: ADMIN_KEYS }).exists?
    end

    def initialize(user)
      @user = user
      @cache = {}
    end

    attr_reader :user

    def role_for(space)
      return nil if user.blank? || space.blank?
      return :admin if admin?

      @cache.fetch(space.id) do
        @cache[space.id] = compute(space)
      end
    end

    def at_least?(space, role)
      current = role_for(space)
      current.present? && ROLE_RANK[current] >= ROLE_RANK[role]
    end

    def can_view_space?(space)
      role_for(space).present?
    end

    def can_view_task?(task)
      role = role_for(task.space)
      return false if role.nil?
      return true unless role == :guest

      guest_participant?(task)
    end

    def can_edit_task?(task)
      role = role_for(task.space)
      return false if role.nil?
      return true unless role == :guest

      guest_participant?(task)
    end

    def guest_participant?(task)
      task.requester_id == user.id ||
        Tasks::Assignee.exists?(task_id: task.id, user_id: user.id) ||
        Tasks::Follower.exists?(task_id: task.id, user_id: user.id)
    end

    # Espaços visíveis (SQL). Convidados veem o espaço, mas só as tarefas em que participam.
    def visible_spaces
      return Tasks::Space.all if admin?
      return Tasks::Space.none if user.blank?

      member_space_ids = Tasks::SpaceMember.where(user_id: user.id).select(:space_id)
      Tasks::Space.where(visibility: :open).or(Tasks::Space.where(id: member_space_ids))
    end

    # Tarefas visíveis (SQL).
    def visible_tasks(scope = ::Task.all)
      return scope if admin?
      return scope.none if user.blank?

      guest_space_ids = Tasks::SpaceMember.where(user_id: user.id, role: :guest).select(:space_id)
      full_space_ids = visible_spaces.where.not(id: guest_space_ids).select(:id)
      participant = ::Task.where(requester_id: user.id)
                          .or(::Task.where(id: Tasks::Assignee.where(user_id: user.id).select(:task_id)))
                          .or(::Task.where(id: Tasks::Follower.where(user_id: user.id).select(:task_id)))
      scope.where(space_id: full_space_ids).or(scope.where(space_id: guest_space_ids, id: participant.select(:id)))
    end

    def admin?
      return @admin if defined?(@admin)

      @admin = self.class.admin?(user)
    end

    private

    def compute(space)
      membership = Tasks::SpaceMember.find_by(space_id: space.id, user_id: user.id)
      return membership.role.to_sym if membership
      return :member if space.visibility_open?

      nil
    end
  end
end

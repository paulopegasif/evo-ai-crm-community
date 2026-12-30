# frozen_string_literal: true

module Tasks
  # Processa menções num corpo rico (tarefa, projeto não, comentário): notifica só menções
  # novas (Tasks::MentionMark) de usuários com acesso, e torna o mencionado seguidor.
  module Mentions
    module_function

    def process(source, task, actor)
      ids = Tasks::RichText.mention_ids(source.body)
      return if ids.empty?

      already = Tasks::MentionMark.where(source: source, user_id: ids).pluck(:user_id).map(&:to_s)
      User.where(id: ids - already).find_each do |user|
        next unless Tasks::Access.new(user).can_view_task?(task)

        Tasks::MentionMark.create!(source: source, user: user)
        task.follow!(user)
        Tasks::Notifier.mentioned(task, user, actor, source)
      rescue ActiveRecord::RecordNotUnique
        next
      end
    end
  end
end

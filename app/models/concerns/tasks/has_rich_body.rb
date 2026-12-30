# frozen_string_literal: true

module Tasks
  # Corpo em JSON do ProseMirror (D6): sanitiza ao salvar e mantém `body_text` para busca.
  module HasRichBody
    extend ActiveSupport::Concern

    included do
      before_validation :sanitize_rich_body, if: :will_save_change_to_body?
    end

    def mentioned_user_ids
      Tasks::RichText.mention_ids(body)
    end

    # Aceita texto puro (API legada `description`) e converte em parágrafos.
    def plain_body=(text)
      self.body = Tasks::RichText.from_plain(text)
    end

    private

    def sanitize_rich_body
      self.body = Tasks::RichText.sanitize(body)
      self.body_text = Tasks::RichText.to_plain(body).presence
    end
  end
end

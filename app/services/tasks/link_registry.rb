# frozen_string_literal: true

module Tasks
  # Tipos de registro que uma tarefa pode vincular (D3). Verticais registram os seus
  # num initializer, ex.: Tasks::LinkRegistry.register('Music::Release', label: :title).
  module LinkRegistry
    Entry = Struct.new(:type, :label, :path, keyword_init: true)

    @entries = {}

    class << self
      def register(type, label:, path: nil)
        @entries[type.to_s] = Entry.new(type: type.to_s, label: label, path: path)
      end

      def allowed?(type)
        @entries.key?(type.to_s)
      end

      def entries
        @entries.values
      end

      def label_for(record)
        entry = @entries[record.class.name]
        return record.to_s unless entry

        entry.label.respond_to?(:call) ? entry.label.call(record) : record.public_send(entry.label).to_s
      end

      def path_for(record)
        entry = @entries[record.class.name]
        entry&.path.respond_to?(:call) ? entry.path.call(record) : nil
      end
    end

    register 'Contact', label: ->(c) { c.name.presence || c.phone_number.presence || c.email.to_s },
                        path: ->(c) { "/contacts/#{c.id}" }
    register 'Conversation', label: ->(c) { "##{c.display_id} #{c.contact&.name}".strip },
                             path: ->(c) { "/conversations/#{c.display_id}" }
  end
end

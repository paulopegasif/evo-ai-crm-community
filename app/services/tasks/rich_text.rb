# frozen_string_literal: true

module Tasks
  # Sanitização por allowlist do documento ProseMirror (D6), conversão para texto e
  # extração de menções. Nada de HTML é armazenado.
  module RichText
    NODES = {
      'doc' => [], 'paragraph' => [], 'heading' => %w[level], 'bullet_list' => [], 'ordered_list' => %w[order],
      'list_item' => [], 'task_list' => [], 'task_item' => %w[checked], 'blockquote' => [], 'code_block' => [],
      'hard_break' => [], 'horizontal_rule' => [], 'mention' => %w[id label], 'text' => []
    }.freeze
    MARKS = { 'bold' => [], 'italic' => [], 'strike' => [], 'code' => [], 'link' => %w[href] }.freeze
    BLOCK_NODES = %w[paragraph heading list_item task_item blockquote code_block].freeze
    SAFE_HREF = %r{\A(https?://|mailto:)}i
    MAX_DEPTH = 20

    module_function

    def sanitize(doc)
      doc = parse(doc)
      return nil if doc.blank?

      clean = clean_node(doc, 0)
      clean && clean['type'] == 'doc' ? clean : { 'type' => 'doc', 'content' => Array(clean ? [clean] : []) }
    end

    def from_plain(text)
      return nil if text.blank?

      { 'type' => 'doc', 'content' => text.to_s.split("\n", -1).map do |line|
        line.empty? ? { 'type' => 'paragraph' } : { 'type' => 'paragraph', 'content' => [{ 'type' => 'text', 'text' => line }] }
      end }
    end

    def to_plain(doc)
      doc = parse(doc)
      return '' if doc.blank?

      blocks = []
      walk_blocks(doc, blocks)
      blocks.join("\n").strip
    end

    def mention_ids(doc)
      ids = []
      collect_mentions(parse(doc), ids)
      ids.uniq
    end

    def parse(doc)
      case doc
      when String then doc.blank? ? nil : JSON.parse(doc)
      when ActionController::Parameters then doc.to_unsafe_h.deep_stringify_keys
      when Hash then doc.deep_stringify_keys
      end
    rescue JSON::ParserError
      nil
    end

    def clean_node(node, depth)
      return nil unless node.is_a?(Hash) && depth <= MAX_DEPTH

      type = node['type'].to_s
      return nil unless NODES.key?(type)

      out = { 'type' => type }
      if type == 'text'
        text = node['text'].to_s
        return nil if text.empty?

        out['text'] = text[0, 20_000]
        marks = Array(node['marks']).filter_map { |m| clean_mark(m) }
        out['marks'] = marks if marks.any?
        return out
      end

      attrs = clean_attrs(type, node['attrs'])
      return nil if type == 'mention' && attrs['id'].blank?

      out['attrs'] = attrs if attrs.any?
      content = Array(node['content']).filter_map { |c| clean_node(c, depth + 1) }
      out['content'] = content if content.any?
      out
    end

    def clean_attrs(type, attrs)
      attrs = attrs.is_a?(Hash) ? attrs.stringify_keys.slice(*NODES[type]) : {}
      attrs['level'] = attrs['level'].to_i.clamp(1, 3) if attrs.key?('level')
      attrs['checked'] = attrs['checked'] == true if attrs.key?('checked')
      attrs['order'] = attrs['order'].to_i if attrs.key?('order')
      attrs['id'] = attrs['id'].to_s[0, 64] if attrs.key?('id')
      attrs['label'] = attrs['label'].to_s[0, 120] if attrs.key?('label')
      attrs
    end

    def clean_mark(mark)
      return nil unless mark.is_a?(Hash) && MARKS.key?(mark['type'].to_s)

      out = { 'type' => mark['type'].to_s }
      if out['type'] == 'link'
        href = mark.dig('attrs', 'href').to_s.strip
        return nil unless href.match?(SAFE_HREF)

        out['attrs'] = { 'href' => href[0, 2048] }
      end
      out
    end

    def walk_blocks(node, blocks)
      return unless node.is_a?(Hash)

      if BLOCK_NODES.include?(node['type']) && Array(node['content']).none? { |c| BLOCK_NODES.include?(c['type']) || c['type']&.end_with?('_list') }
        blocks << inline_text(node)
      else
        Array(node['content']).each { |c| walk_blocks(c, blocks) }
      end
    end

    def inline_text(node)
      Array(node['content']).map do |c|
        case c['type']
        when 'text' then c['text']
        when 'mention' then "@#{c.dig('attrs', 'label')}"
        when 'hard_break' then "\n"
        else inline_text(c)
        end
      end.join
    end

    def collect_mentions(node, ids)
      return unless node.is_a?(Hash)

      ids << node.dig('attrs', 'id').to_s if node['type'] == 'mention' && node.dig('attrs', 'id').present?
      Array(node['content']).each { |c| collect_mentions(c, ids) }
    end
  end
end

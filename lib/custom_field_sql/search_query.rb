# frozen_string_literal: true

require 'strscan'

module CustomFieldSql
  # The query of a sql_search field, to check a value that is saved.
  class SearchQuery
    LIMIT = /\s+limit\s+\d+(\s*,\s*\d+|\s+offset\s+\d+)?\s*\z/i
    ISSUE_ATTRIBUTES = %w(project_id tracker_id status_id priority_id category_id assigned_to_id fixed_version_id
                          parent_issue_id subject start_date due_date done_ratio)

    def initialize(custom_field, customized)
      @custom_field = custom_field
      @customized = customized
      @connection = ActiveRecord::Base.connection
    end

    # Can the form find this value? The search term is not known here, so the query
    # runs with the value itself as the term, and then with an empty term and without
    # its row limit. A query with a parameter that only the browser can work out is
    # not checked.
    def offers?(value)
      by_value = sql_for(value)
      return true if returns?(by_value, value)

      by_nothing = sql_for('')
      by_nothing != by_value && returns?(by_nothing.sub(LIMIT, ''), value)
    rescue KeyError
      true
    rescue ActiveRecord::StatementInvalid, ArgumentError => e
      Rails.logger.error("custom_field_sql: the query of field #{@custom_field.id} failed: #{e.message}")
      false
    end

    private

    def sql_for(term)
      SqlTemplate.render(@custom_field.sql, form_values(term).merge('term' => term, 'custom_field_id' => @custom_field.id),
                         trusted: { project_id: project_id || 'null', issue_id: issue_id || 'null' }).sub(/;\s*\z/, '')
    end

    # The database looks the value up, as the query can return a whole table. In a
    # savepoint: a query that fails must not break the save around it.
    def returns?(sql, value)
      type = SqlTemplate.dialect_of(@connection) == :mysql ? 'char' : 'text'
      lookup = "select distinct value from (#{sql}\n) offered " \
               "where trim(cast(value as #{type})) = #{@connection.quote(value.strip)}"
      rows = ActiveRecord::Base.transaction(requires_new: true) { @connection.select_values(lookup) }
      rows.map(&:to_s).any? { |found| found == value || found.strip == value }
    end

    def project_id
      case @customized
      when Project then @customized.id || @customized.parent_id
      when Issue, TimeEntry then @customized.project_id
      end
    end

    def issue_id
      case @customized
      when Issue then @customized.id
      when TimeEntry then @customized.issue_id
      end
    end

    # The form parameters ("p0='%'+$('#issue_tracker_id').val()+'%'") as the browser
    # works them out, for texts and form fields joined with +. Others are left out.
    def form_values(term)
      @custom_field.form_params.to_s.each_line.with_object({}) do |line, values|
        name, expression = line.chomp.split('=', 2)
        value = evaluate(expression.to_s, term)
        values[name] = value unless value.nil?
      end
    end

    def evaluate(expression, term)
      scanner = StringScanner.new(expression.strip.chomp(';'))
      result = +''
      loop do
        scanner.skip(/\s*/)
        if scanner.scan(/'([^'\\]*)'|"([^"\\]*)"/)
          result << (scanner[1] || scanner[2])
        elsif scanner.scan(/\$\(\s*(['"])#([\w-]+)\1\s*\)\.val\(\)/)
          value = input_value(scanner[2], term)
          return if value.nil?

          result << value
        else
          return
        end
        scanner.skip(/\s*/)
        return result if scanner.eos?
        return unless scanner.skip(/\+/)
      end
    end

    def input_value(id, term)
      if (field_id = id[/_custom_field_values_(\d+)\z/, 1])
        return term if field_id.to_i == @custom_field.id

        Array.wrap(@customized.custom_field_value(field_id)).join(',')
      elsif @customized.is_a?(Issue) && ISSUE_ATTRIBUTES.include?(id.delete_prefix('issue_'))
        @customized.send(id.delete_prefix('issue_')).to_s
      end
    end
  end
end

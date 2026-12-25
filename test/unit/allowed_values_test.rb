# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# A value that changes must be one the form offers, whichever way it is saved.
class CustomFieldSqlAllowedValuesTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :user_preferences, :members, :member_roles, :roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations, :workflows, :time_entries

  REFUSED = 'is not included in the list'

  def setup
    User.current = User.find(2)
    I18n.locale = :en
    @issue = Issue.find(1)
  end

  def field(name, attributes)
    IssueCustomField.create!({ name: name, is_for_all: true, trackers: Tracker.all }.merge(attributes))
  end

  def list(sql = "select subject, id from issues where project_id = 1 and id <> coalesce(%id%, 0) order by id", attributes = {})
    @list ||= field('Other issue', { field_format: 'sql', sql: sql }.merge(attributes))
  end

  def search(sql = nil, attributes = {})
    @search ||= field('Search', { field_format: 'sql_search', strict_selection: '1', sql: sql }.merge(attributes))
  end

  def errors_for(field, value, issue = @issue)
    issue = Issue.find(issue.id) if issue.persisted?
    issue.custom_field_values = { field.id.to_s => value }
    issue.valid?
    issue.errors.full_messages
  end

  def assert_refused(field, value, issue = @issue)
    assert_equal ["#{field.name} #{REFUSED}"], errors_for(field, value, issue), value.inspect
  end

  def assert_accepted(field, value, issue = @issue)
    assert_equal [], errors_for(field, value, issue), value.inspect
  end

  def store(field, *values)
    values.each { |value| CustomValue.create!(custom_field: field, customized: @issue, value: value) }
  end

  # ------------------------------------------------------------------ sql

  def test_sql_accepts_what_the_form_of_that_issue_offers
    list
    assert_accepted list, '2'
    assert_accepted list, 2 # a number in the JSON of a REST request
    assert_accepted list, ''
    assert_refused list, '1'     # the issue itself: another issue may have it
    assert_accepted list, '1', Issue.find(2)
    assert_refused list, '99999'
    assert_refused list, 'Add ingredients categories' # the label
  end

  def test_sql_checks_a_new_issue
    list
    issue = Issue.new(project_id: 1, tracker_id: 1, author_id: 2, subject: 'New', priority: IssuePriority.first)
    assert_refused list, '99999', issue
    assert_accepted list, '1', issue
  end

  def test_sql_multiple_checks_only_the_added_values
    list("select subject, id from issues where project_id = 1", multiple: true)
    store(list, '4', '2') # 4 is not in project 1
    assert_accepted list, %w(4 2 3)
    assert_accepted list, %w(4)
    assert_refused list, %w(4 2 5)
  end

  def test_an_unknown_stored_value_does_not_stop_other_changes
    list
    search("select subject as value from issues")
    store(list, '99999')
    store(search, 'gone')
    other = field('Text', field_format: 'string')
    issue = Issue.find(1)
    issue.custom_field_values = { other.id.to_s => 'x', list.id.to_s => '99999', search.id.to_s => 'gone' }
    assert issue.save, issue.errors.full_messages.inspect
    assert_refused list, '88888'
  end

  def test_the_form_keeps_an_unknown_stored_value
    list
    store(list, '99999')
    value = Issue.find(1).custom_field_values.detect { |v| v.custom_field == list }
    assert_equal ['99999'], list.format.possible_custom_value_options(value).last
  end

  def test_a_required_sql_field_takes_no_empty_value
    list("select subject, id from issues", is_required: true)
    assert_equal ["Other issue cannot be blank"], errors_for(list, '')
  end

  # ------------------------------------------------------------------ sql_search

  def test_strict_search_accepts_only_what_the_query_returns
    search("select subject as value, id as label from issues " \
           "where project_id = %{project_id} and subject like '%%%{term}%%' order by id")
    assert_accepted search, 'Add ingredients categories'
    assert_accepted search, ''
    assert_refused search, 'Add ingredients'
    assert_refused search, 'Issue on project 2' # another project
    assert_refused search, "' or 1=1 --"
    assert_refused search, '%'
  end

  def test_a_search_without_strict_selection_takes_any_text
    search("select subject as value from issues", strict_selection: '0')
    assert_accepted search, 'Nothing like it'
  end

  # the value is an id, the term searches the label, and there is a limit
  def test_strict_search_on_another_column
    search("select id as value, subject as label from issues where subject like '%%%{term}%%' order by id limit 2")
    assert_accepted search, '7'
    assert_refused search, '99999'
  end

  # without a term the query could return a whole table
  def test_the_database_looks_the_value_up
    search("select id as value, subject as label from issues where subject like '%%%{term}%%' order by id limit 20; ")
    rows = []
    count = ->(*, payload) { rows << payload[:row_count] if payload[:sql].include?('as label') }
    ActiveSupport::Notifications.subscribed(count, 'sql.active_record') { assert_accepted search, '7' }
    assert_equal [0, 1], rows
    rows.clear
    search.update!(sql: "select id as value, subject as label from issues")
    ActiveSupport::Notifications.subscribed(count, 'sql.active_record') { assert_accepted search, '7' }
    assert_equal [1], rows
  end

  def test_values_of_other_types_and_with_spaces
    search("select cast(id as char(10)) as value from issues where subject like '%%%{term}%%' -- padded in PostgreSQL")
    assert_accepted search, '7'
    assert_refused search, '77777'
  end

  # without the term the limit is part of the answer
  def test_a_limit_without_a_term_counts
    search("select id as value from issues order by id limit 2")
    assert_accepted search, '2'
    assert_refused search, '3'
  end

  def test_strict_search_with_form_parameters
    other = field('Part', field_format: 'string')
    search("select subject as value from issues where tracker_id = %{t} and subject like '%{p0}' and subject like '%{p1}'",
           form_params: "t=$('#issue_tracker_id').val()\r\n" \
                        "p0='%'+$('#issue_custom_field_values_#{other.id}').val()+\"%\"\r\n" \
                        "p1='%' + $(\"#issue_custom_field_values_SELF\").val() + '%';")
    search.update!(form_params: search.form_params.sub('SELF', search.id.to_s))
    store(other, 'recipes')
    assert_accepted search, 'Cannot print recipes'
    assert_refused search, 'Error 281 when updating a recipe' # "recipe", not "recipes"
    issue = Issue.find(1)
    issue.custom_field_values = { other.id.to_s => 'recipe', search.id.to_s => 'Error 281 when updating a recipe' }
    assert issue.valid?
    issue.tracker_id = 2
    assert !issue.valid?
  end

  def test_a_parameter_only_the_browser_knows_leaves_the_field_unchecked
    search("select subject as value from issues where '%{p0}' = 'new'", form_params: "p0=window.location.toString().split('/').pop()")
    assert_accepted search, 'Anything'
  end

  def test_an_unused_parameter_does_not_matter
    search("select subject as value from issues", form_params: "p0=window.name")
    assert_refused search, 'Anything'
  end

  def test_strict_multi_select_checks_the_added_values
    search("select subject as value from issues where subject like '%{term}%%'", multi_select: '1')
    store(search, '["gone"]')
    assert_accepted search, '["gone","Cannot print recipes"]'
    assert_refused search, '["gone","Nothing like it"]'
    assert_accepted search, ''
  end

  def test_a_failing_query_refuses_the_value_and_leaves_the_transaction_alone
    search("select nope as value from issues")
    assert_refused search, 'Anything'
    search.destroy
    list("select nope from issues")
    assert_refused list, 'Anything'
    assert_equal 'Cannot print recipes', Issue.find(1).subject
  end

  def test_a_field_with_an_external_database_is_not_checked
    search("select 1 as value", db_config: 'nowhere')
    assert_accepted search, 'Anything'
  end

  # the default value of this format is a query, not a value
  def test_a_strict_field_with_a_default_value_can_be_saved
    search("select subject as value from issues", default_value: "select 'Start'")
    issue = Issue.new(project_id: 1, tracker_id: 1, author_id: 2, subject: 'New', priority: IssuePriority.first)
    assert issue.valid?, issue.errors.full_messages.inspect
    assert_equal 'Start', issue.custom_field_value(search)
  end

  def test_fields_of_projects_and_time_entries_use_their_own_ids
    sql = "select identifier as value from projects where id = %{project_id}"
    on_project = ProjectCustomField.create!(name: 'Own project', field_format: 'sql_search', strict_selection: '1', sql: sql)
    project = Project.find(1)
    project.custom_field_values = { on_project.id.to_s => 'ecookbook' }
    assert project.valid?
    project.custom_field_values = { on_project.id.to_s => 'onlinestore' }
    assert !project.valid?
    on_time = TimeEntryCustomField.create!(name: 'Own issue', field_format: 'sql_search', strict_selection: '1',
                                           sql: "select id as value from issues where id = %{issue_id}")
    entry = TimeEntry.find(1)
    entry.custom_field_values = { on_time.id.to_s => entry.issue_id.to_s }
    assert entry.valid?, entry.errors.full_messages.inspect
    entry.custom_field_values = { on_time.id.to_s => '99999' }
    assert !entry.valid?
  end

  # ------------------------------------------------------------------ import

  def import_with(field, text)
    import = IssueImport.new(user_id: 2, filename: 'synthetic')
    import.settings = { 'mapping' => { 'project_id' => '1', 'tracker' => 'value:1', 'subject' => '0', "cf_#{field.id}" => '1' } }
    import.send(:build_object, ['Imported', text], nil)
  end

  def test_an_import_refuses_an_unknown_option
    list
    issue = import_with(list, 'Nothing like it')
    assert !issue.valid?
    assert_equal ["Other issue #{REFUSED}"], issue.errors.full_messages
    issue = import_with(list, 'add ingredients categories')
    assert issue.valid?, issue.errors.full_messages.inspect
    assert_equal '2', issue.custom_field_value(list)
    assert import_with(list, nil).valid?
  end

  def test_an_import_names_an_option_by_its_value_too
    list
    issue = import_with(list, '2')
    assert issue.valid?, issue.errors.full_messages.inspect
    assert_equal '2', issue.custom_field_value(list)
    assert !import_with(list, '1 2').valid?
  end

  def test_an_import_refuses_an_unknown_option_among_several
    list("select identifier, id from projects", multiple: true)
    assert_equal %w(1 2), import_with(list, 'eCookbook, onlinestore').custom_field_value(list)
    assert import_with(list, 'eCookbook, onlinestore').valid?
    assert !import_with(list, 'eCookbook, nope').valid?
  end

  def test_an_import_matches_options_that_are_numbers
    list("select id from issues")
    assert_equal '2', import_with(list, '2').custom_field_value(list)
    assert !import_with(list, '99999').valid?
  end

  def test_an_import_leaves_a_read_only_field_alone
    list
    WorkflowPermission.create!(role_id: 1, tracker_id: 1, old_status_id: 1, field_name: list.id.to_s, rule: 'readonly')
    assert import_with(list, 'Nothing like it').valid?
  end
end

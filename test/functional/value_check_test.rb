# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# "Check the value on the server": when a save runs the query of a field.
class CustomFieldSqlValueCheckTest < Redmine::ControllerTest
  tests IssuesController

  fixtures :projects, :users, :email_addresses, :user_preferences, :members, :member_roles, :roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations, :workflows

  MARK = '/* counted */'
  REFUSED = 'is not included in the list'

  def setup
    User.current = User.find(2)
    I18n.locale = :en
    @request.session[:user_id] = 2
    # redmine_view_issue_description refuses the issue pages to roles without its own permission
    Role.find(1).add_permission!(:view_issue_description) if Redmine::Plugin.installed?(:redmine_view_issue_description)
    @list = field('List', 'sql', "select subject, id from issues where id in (2, 3) #{MARK}")
    @search = field('Search', 'sql_search', "select subject as value from issues where id in (2, 3) #{MARK}", strict_selection: '1')
    @text = field('Text', 'string', nil)
    @found = { @list.id.to_s => '2', @search.id.to_s => Issue.find(2).subject }
    @gone = { @list.id.to_s => '999', @search.id.to_s => 'Gone' }
  end

  def field(name, format, sql, attributes = {})
    field = IssueCustomField.new({ name: name, field_format: format, is_for_all: true, trackers: Tracker.all }.merge(attributes))
    field.sql = sql if sql
    field.save!
    field
  end

  def check(mode)
    [@list, @search].each { |field| field.update!(value_check: mode) }
  end

  def store(values)
    CustomValue.where(customized_type: 'Issue', customized_id: 1).delete_all
    values.each { |id, value| CustomValue.create!(custom_field_id: id, customized: Issue.find(1), value: value) }
  end

  # The number of queries of the two fields, and the errors
  def save(values, issue = Issue.find(1))
    queries = 0
    count = ->(*, payload) { queries += 1 if payload[:sql].include?(MARK) }
    ActiveSupport::Notifications.subscribed(count, 'sql.active_record') do
      issue.custom_field_values = values if values.any?
      issue.save
    end
    [queries, issue.errors.full_messages]
  end

  def new_issue
    Issue.new(project_id: 1, tracker_id: 1, author_id: 2, subject: 'New', priority: IssuePriority.first)
  end

  def refused
    ["List #{REFUSED}", "Search #{REFUSED}"]
  end

  def test_a_save_without_a_change_of_the_value_runs_no_query
    [nil, '', 'changed', 'unknown'].each do |mode|
      check(mode)
      [@found, @gone].each do |stored|
        store(stored)
        assert_equal [0, []], save(stored), mode.inspect
        assert_equal [0, []], save(stored.merge(@text.id.to_s => "text #{mode}")), mode.inspect
      end
    end
  end

  def test_the_form_sent_back_unchanged
    %w[changed never].each do |mode|
      check(mode)
      store(@found)
      queries = 0
      count = ->(*, payload) { queries += 1 if payload[:sql].include?(MARK) }
      ActiveSupport::Notifications.subscribed(count, 'sql.active_record') do
        put :update, params: { id: 1, issue: { subject: "Saved #{mode}", custom_field_values: @found.merge(@text.id.to_s => mode) } }
      end
      assert_redirected_to '/issues/1'
      assert_equal 0, queries, mode
      assert_equal "Saved #{mode}", Issue.find(1).subject
    end
  end

  def test_a_changed_value_is_checked
    check('changed')
    store(@found)
    other = { @list.id.to_s => '3', @search.id.to_s => Issue.find(3).subject }
    assert_equal [2, []], save(other)
    assert_equal refused, save(@gone).last
    assert_equal refused, save(@gone, new_issue).last
  end

  def test_never_checks_nothing
    check('never')
    store(@found)
    assert_equal [0, []], save(@gone)
    assert_equal '999', Issue.find(1).custom_field_value(@list)
    assert_equal [0, []], save(@gone, new_issue)
  end

  def test_an_import_leaves_an_unknown_option_empty_when_the_field_is_never_checked
    check('never')
    import = IssueImport.new
    import.user = User.find(2)
    import.settings = { 'mapping' => { 'project_id' => '1', 'tracker' => 'value:1', 'subject' => '0', "cf_#{@list.id}" => '1' } }
    issue = import.send(:build_object, %w[Imported Nowhere], import.items.build(position: 1))
    assert_equal 'Imported', issue.subject
    assert_equal '', issue.custom_field_value(@list).to_s
  end
end

class CustomFieldSqlValueCheckSettingTest < Redmine::ControllerTest
  tests CustomFieldsController

  def setup
    @request.session[:user_id] = 1
  end

  def test_the_setting_of_a_field
    %w[sql sql_search].each do |format|
      field = IssueCustomField.new(name: "Setting #{format}", field_format: format)
      field.sql = 'select 1 as value, 1'
      field.save!
      get :edit, params: { id: field.id }
      assert_select 'select[name=?] option', 'custom_field[value_check]', 2
      # with sql_search the check needs strict selection, so it stands under it
      before = format == 'sql' ? 'custom_field[sql]' : 'custom_field[strict_selection]'
      assert_select "p:has([name='#{before}']) + p select[name='custom_field[value_check]']", 1
      assert_select 'select[name=?] option[selected]', 'custom_field[value_check]', text: 'Only when the value changes'

      put :update, params: { id: field.id, custom_field: { value_check: 'never' } }
      assert_equal 'never', CustomField.find(field.id).value_check
      get :edit, params: { id: field.id }
      assert_select 'select[name=?] option[selected]', 'custom_field[value_check]', text: 'Never'
    end
  end
end

require File.expand_path('../../test_helper', __FILE__)

class CustomFieldSqlIssuesControllerTest < Redmine::ControllerTest
  tests IssuesController
  fixtures :projects, :users, :email_addresses, :user_preferences, :members, :member_roles, :roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations,
           :workflows, :custom_fields, :custom_fields_projects, :custom_fields_trackers, :custom_values

  def setup
    @list = IssueCustomField.create!(name: 'Other issues', field_format: 'sql', is_for_all: true, trackers: Tracker.all,
                                     sql: "select subject, id from issues where project_id = 1 and id <> coalesce(%id%, 0) order by id")
    @search = IssueCustomField.create!(name: 'Subject search', field_format: 'sql_search', is_for_all: true,
                                       trackers: Tracker.all, sql: "select subject as value from issues", form_params: '')
    # redmine_view_issue_description refuses the issue pages to roles without its own permission
    Role.find(1).add_permission!(:view_issue_description) if Redmine::Plugin.installed?(:redmine_view_issue_description)
    @request.session[:user_id] = 2
  end

  def test_edit_form
    get :edit, params: { id: 1 }
    assert_response :success
    assert_select "select#issue_custom_field_values_#{@list.id}" do
      assert_select 'option[value="2"]', text: 'Add ingredients categories'
      assert_select 'option[value="1"]', 0
    end
    assert_include "observeSqlField('issue_custom_field_values_#{@search.id}'", response.body
  end

  def test_new_form
    get :new, params: { project_id: 1 }
    assert_response :success
    assert_select "select#issue_custom_field_values_#{@list.id} option[value=\"1\"]"
    assert_include "issue_id=&custom_field_id=#{@search.id}", response.body
  end

  # GEOxyz #6600
  def test_bulk_edit_form
    get :bulk_edit, params: { ids: [1, 2] }
    assert_response :success
    assert_select "select#issue_custom_field_values_#{@list.id} option[value=\"3\"]"
    assert_include "observeSqlField('issue_custom_field_values_#{@search.id}', " \
                   "'/custom_sql_search/search?project_id=1&custom_field_id=#{@search.id}'", response.body
  end

  def test_bulk_update_sets_both_fields
    post :bulk_update, params: { ids: [1, 2], issue: { custom_field_values: { @list.id.to_s => '3', @search.id.to_s => 'Picked' } } }
    assert_response 302
    assert_equal ['3', '3'], [1, 2].map { |id| Issue.find(id).custom_field_value(@list) }
    assert_equal ['Picked', 'Picked'], [1, 2].map { |id| Issue.find(id).custom_field_value(@search) }
  end

  def test_bulk_update_names_the_issue_a_value_is_not_for
    post :bulk_update, params: { ids: [1, 2], issue: { custom_field_values: { @list.id.to_s => '2' } } } # not for issue 2 itself
    assert_response :success
    assert_equal '2', Issue.find(1).custom_field_value(@list)
    assert_select '#errorExplanation li', text: /Other issues is not included in the list: #2/
  end

  def test_api_refuses_a_value_the_form_does_not_offer
    @search.update!(strict_selection: '1')
    with_settings rest_api_enabled: '1' do
      { @list => '99999', @search => 'Nothing like it' }.each do |field, value|
        @request.env['HTTP_X_REDMINE_API_KEY'] = User.find(2).api_key
        put :update, params: { id: 1, format: 'json', issue: { custom_fields: [{ id: field.id, value: value }] } }
        assert_response :unprocessable_content
        assert_equal ["#{field.name} is not included in the list"], JSON.parse(response.body)['errors']
      end
    end
  end
end

class Conversations::PermissionFilterService
  attr_reader :conversations, :user, :account

  # Base: upstream v4.20.3-fazer-ai.156 (aceita plan_hint_selective_filter:, usado por
  # Conversations::FilterService e pelos contadores de não-lidas).
  # Customização: agentes veem apenas conversas onde são assignee OU participante,
  # exceto quando a conta tem "Agentes veem todas as conversas" ativado.
  def initialize(conversations, user, account, plan_hint_selective_filter: false)
    @conversations = conversations
    @user = user
    @account = account
    @plan_hint_selective_filter = plan_hint_selective_filter
  end

  def perform
    return conversations if user_role == 'administrator'

    # Quando o Super Admin ativou "Agentes veem todas as conversas" para esta conta
    return conversations if account_allows_agent_see_all?

    accessible_conversations
  end

  private

  def account_allows_agent_see_all?
    (account.custom_attributes || {}).fetch('agent_see_all_conversations', false) == true
  end

  def accessible_conversations
    scope = @plan_hint_selective_filter ? hinted_inbox_conversations : inbox_conversations

    # Agentes veem conversas onde são assignee OU participante (subquery em vez de pluck)
    participant_subquery = ConversationParticipant
                           .where(user_id: user.id)
                           .select(:conversation_id)

    scope.where(assignee_id: user.id).or(scope.where(id: participant_subquery))
  end

  def inbox_conversations
    conversations.where(inbox: user.inboxes.where(account_id: account.id))
  end

  # Mesmas linhas de inbox_conversations. `inbox_id + 0` evita que o planner conduza a
  # query por um scan de inbox, que ele subestima quando há um filtro muito seletivo
  # (ex.: etiquetas) em contas grandes (CW-7787).
  def hinted_inbox_conversations
    conversations.where(
      '(conversations.inbox_id + 0) IN (
        SELECT inbox_members.inbox_id FROM inbox_members
        INNER JOIN inboxes ON inboxes.id = inbox_members.inbox_id
        WHERE inbox_members.user_id = :user_id AND inboxes.account_id = :account_id
      )',
      user_id: user.id, account_id: account.id
    )
  end

  def account_user
    @account_user ||= AccountUser.find_by(account_id: account.id, user_id: user.id)
  end

  def user_role
    account_user&.role
  end
end

Conversations::PermissionFilterService.prepend_mod_with('Conversations::PermissionFilterService')

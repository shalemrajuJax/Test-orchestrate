/*****************************************************************
Name:          Record360CardService
============================================================
Purpose:       Information Agent action that shows one Account, Contact,
               Opportunity or Case with its related records as a result card.
               It does NOT query records itself: it runs the matching
               Record360_Get_<Object> Flow, which does every lookup, and
               reshapes the Flow's record outputs into the Record360Card
               data shape. That shape is the Custom Lightning Type
               c__record360Card, drawn by the record360CardRenderer LWC.
               Security: the class is "with sharing", so the Flow (API 68,
               default run context) applies the running user's sharing, and
               every record is passed through Security.stripInaccessible
               before any field is shown, so field-level security applies.
============================================================
History
-------
VERSION  AUTHOR                 DATE         DETAIL    DESCRIPTION
1.0      Revecast Orchestrate   08/12/2026   Created   Information Agent result card
1.1      Revecast Orchestrate   08/12/2026   Changed   Several matches: one block per match with all its
                                                       detail fields (matches), not a 3-column table
1.2      Revecast Orchestrate   09/12/2026   Changed   Case details show Description instead of Origin;
                                                       new mainRecordOnly input hides related sections
1.3      Revecast Orchestrate   09/12/2026   Changed   Related sections for Accounts only; Contact,
                                                       Opportunity and Case cards show the record alone
1.4      Revecast Orchestrate   22/12/2026   Changed   Case lists by status group (Open, Closed,
                                                       In Progress, All), optionally only the user's
                                                       own Cases, via Flow Record360_List_Cases
1.5      Revecast Orchestrate   23/12/2026   Changed   Account cards: new relatedOnly input shows the
                                                       Account name and one related table only
1.6      Revecast Orchestrate   23/12/2026   Changed   Case tables: new sortBy input (Priority high to
                                                       low or low to high, Newest, Oldest)
1.7      Revecast Orchestrate   23/12/2026   Changed   New priorityFilter input for Case tables and Case
                                                       lists (filtered before counting); sortBy also
                                                       orders Contact tables (name, newest, oldest) and
                                                       Opportunity tables (amount, close date, name,
                                                       newest, oldest)
*****************************************************************/
public with sharing class Record360CardService {

    // Objects this action can show; each maps to one Record360_Get_<Object> Flow.
    private static final Set<String> SUPPORTED_OBJECTS = new Set<String>{ 'Account', 'Contact', 'Opportunity', 'Case' };
    private static final String FLOW_PREFIX = 'Record360_Get_';
    // The only object whose card shows related records.
    private static final String ACCOUNT_OBJECT = 'Account';
    private static final String BLANK = '-';
    private static final String STATUS_OK = 'OK';
    private static final String STATUS_SEVERAL = 'SEVERAL';
    private static final String STATUS_NONE = 'NOT_FOUND';
    private static final String STATUS_NEEDS_INPUT = 'NEEDS_INPUT';
    private static final String STATUS_LIST = 'LIST';
    private static final String CASE_OBJECT = 'Case';
    // Flow that lists Cases by status group; runs as the signed-in user.
    private static final String LIST_FLOW = 'Record360_List_Cases';
    // Most Cases drawn on one list card (newest first); the count still covers all of them.
    private static final Integer MAX_LIST_ROWS = 20;
    // Accepted status groups (lower case => the value the Flow expects).
    // In Progress means Working or Escalated: the org has no In Progress status.
    private static final Map<String, String> LIST_GROUPS = new Map<String, String>{
        'open' => 'Open', 'closed' => 'Closed', 'in progress' => 'In Progress', 'all' => 'All'
    };

    // Related sections per object, in display order: Flow output variable => section object.
    private static final Map<String, List<List<String>>> RELATED = new Map<String, List<List<String>>>{
        'Account' => new List<List<String>>{ new List<String>{ 'varR_Contacts', 'Contact' }, new List<String>{ 'varR_Opportunities', 'Opportunity' }, new List<String>{ 'varR_Cases', 'Case' } },
        'Contact' => new List<List<String>>{ new List<String>{ 'varR_Account', 'Account' }, new List<String>{ 'varR_Opportunities', 'Opportunity' }, new List<String>{ 'varR_Cases', 'Case' } },
        'Opportunity' => new List<List<String>>{ new List<String>{ 'varR_Account', 'Account' }, new List<String>{ 'varR_Contacts', 'Contact' }, new List<String>{ 'varR_Cases', 'Case' } },
        'Case' => new List<List<String>>{ new List<String>{ 'varR_Account', 'Account' }, new List<String>{ 'varR_Contact', 'Contact' }, new List<String>{ 'varR_Opportunities', 'Opportunity' } }
    };

    // Fixed table columns per object (same for every matching and every related record).
    private static final Map<String, List<String>> COLUMN_LABELS = new Map<String, List<String>>{
        'Account' => new List<String>{ 'Name', 'Industry', 'Phone' },
        'Contact' => new List<String>{ 'Name', 'Title', 'Email', 'Phone' },
        'Opportunity' => new List<String>{ 'Name', 'Stage', 'Amount', 'Close Date' },
        'Case' => new List<String>{ 'Case', 'Subject', 'Status', 'Priority' }
    };
    private static final Map<String, List<String>> COLUMN_FIELDS = new Map<String, List<String>>{
        'Account' => new List<String>{ 'Industry', 'Phone' },
        'Contact' => new List<String>{ 'Title', 'Email', 'Phone' },
        'Opportunity' => new List<String>{ 'StageName', 'Amount', 'CloseDate' },
        'Case' => new List<String>{ 'Subject', 'Status', 'Priority' }
    };

    // Detail fields of the main record (label => API name), all from the Flow's allowlist.
    private static final Map<String, List<List<String>>> DETAIL_FIELDS = new Map<String, List<List<String>>>{
        'Account' => new List<List<String>>{ new List<String>{ 'Type', 'Type' }, new List<String>{ 'Industry', 'Industry' }, new List<String>{ 'Phone', 'Phone' }, new List<String>{ 'Website', 'Website' }, new List<String>{ 'Billing City', 'BillingCity' }, new List<String>{ 'Billing State', 'BillingState' }, new List<String>{ 'Billing Country', 'BillingCountry' }, new List<String>{ 'Rating', 'Rating' }, new List<String>{ 'Employees', 'NumberOfEmployees' }, new List<String>{ 'Annual Revenue', 'AnnualRevenue' } },
        'Contact' => new List<List<String>>{ new List<String>{ 'Title', 'Title' }, new List<String>{ 'Department', 'Department' }, new List<String>{ 'Email', 'Email' }, new List<String>{ 'Phone', 'Phone' } },
        'Opportunity' => new List<List<String>>{ new List<String>{ 'Stage', 'StageName' }, new List<String>{ 'Amount', 'Amount' }, new List<String>{ 'Close Date', 'CloseDate' }, new List<String>{ 'Probability (%)', 'Probability' }, new List<String>{ 'Type', 'Type' } },
        'Case' => new List<List<String>>{ new List<String>{ 'Subject', 'Subject' }, new List<String>{ 'Status', 'Status' }, new List<String>{ 'Priority', 'Priority' }, new List<String>{ 'Description', 'Description' }, new List<String>{ 'Type', 'Type' }, new List<String>{ 'Created', 'CreatedDate' } }
    };

    // relatedOnly values the agent may pass (any case, singular or plural) => section object.
    private static final Map<String, String> RELATED_ONLY = new Map<String, String>{
        'cases' => 'Case', 'case' => 'Case', 'contacts' => 'Contact', 'contact' => 'Contact',
        'opportunities' => 'Opportunity', 'opportunity' => 'Opportunity'
    };

    // sortBy values the agent may pass (lower case, spaces collapsed) => sort key.
    private static final String SORT_PRIORITY_DESC = 'PRIORITY_DESC';
    private static final String SORT_PRIORITY_ASC = 'PRIORITY_ASC';
    private static final String SORT_NEWEST = 'NEWEST';
    private static final String SORT_OLDEST = 'OLDEST';
    private static final String SORT_NAME_ASC = 'NAME_ASC';
    private static final String SORT_NAME_DESC = 'NAME_DESC';
    private static final String SORT_AMOUNT_DESC = 'AMOUNT_DESC';
    private static final String SORT_AMOUNT_ASC = 'AMOUNT_ASC';
    private static final String SORT_CLOSE_ASC = 'CLOSE_ASC';
    private static final String SORT_CLOSE_DESC = 'CLOSE_DESC';
    private static final Map<String, String> SORT_KEYS = new Map<String, String>{
        'priority high to low' => SORT_PRIORITY_DESC, 'priority desc' => SORT_PRIORITY_DESC, 'high to low' => SORT_PRIORITY_DESC,
        'priority low to high' => SORT_PRIORITY_ASC, 'priority asc' => SORT_PRIORITY_ASC, 'low to high' => SORT_PRIORITY_ASC,
        'newest' => SORT_NEWEST, 'newest first' => SORT_NEWEST, 'oldest' => SORT_OLDEST, 'oldest first' => SORT_OLDEST,
        'name a to z' => SORT_NAME_ASC, 'name asc' => SORT_NAME_ASC, 'a to z' => SORT_NAME_ASC,
        'name z to a' => SORT_NAME_DESC, 'name desc' => SORT_NAME_DESC, 'z to a' => SORT_NAME_DESC,
        'amount high to low' => SORT_AMOUNT_DESC, 'amount desc' => SORT_AMOUNT_DESC,
        'amount low to high' => SORT_AMOUNT_ASC, 'amount asc' => SORT_AMOUNT_ASC,
        'close date soonest' => SORT_CLOSE_ASC, 'close date asc' => SORT_CLOSE_ASC,
        'close date latest' => SORT_CLOSE_DESC, 'close date desc' => SORT_CLOSE_DESC
    };
    // Words shown to the user for each sort key.
    private static final Map<String, String> SORT_LABELS = new Map<String, String>{
        SORT_PRIORITY_DESC => 'priority, high to low', SORT_PRIORITY_ASC => 'priority, low to high',
        SORT_NEWEST => 'newest first', SORT_OLDEST => 'oldest first',
        SORT_NAME_ASC => 'name, A to Z', SORT_NAME_DESC => 'name, Z to A',
        SORT_AMOUNT_DESC => 'amount, high to low', SORT_AMOUNT_ASC => 'amount, low to high',
        SORT_CLOSE_ASC => 'close date, soonest first', SORT_CLOSE_DESC => 'close date, latest first'
    };
    // Which sort keys each table accepts; any other key leaves that table in its default order.
    private static final Map<String, Set<String>> SORTS_FOR = new Map<String, Set<String>>{
        'Case' => new Set<String>{ SORT_PRIORITY_DESC, SORT_PRIORITY_ASC, SORT_NEWEST, SORT_OLDEST },
        'Contact' => new Set<String>{ SORT_NAME_ASC, SORT_NAME_DESC, SORT_NEWEST, SORT_OLDEST },
        'Opportunity' => new Set<String>{ SORT_AMOUNT_DESC, SORT_AMOUNT_ASC, SORT_CLOSE_ASC, SORT_CLOSE_DESC, SORT_NAME_ASC, SORT_NAME_DESC, SORT_NEWEST, SORT_OLDEST }
    };
    // Sortable field per key (null = by Created Date, or by the Flow's created-date order).
    private static final Map<String, String> SORT_FIELDS = new Map<String, String>{
        SORT_NAME_ASC => 'Name', SORT_NAME_DESC => 'Name', SORT_AMOUNT_DESC => 'Amount', SORT_AMOUNT_ASC => 'Amount',
        SORT_CLOSE_ASC => 'CloseDate', SORT_CLOSE_DESC => 'CloseDate'
    };
    private static final Set<String> DESCENDING_SORTS = new Set<String>{ SORT_NAME_DESC, SORT_AMOUNT_DESC, SORT_CLOSE_DESC };
    private static final String PRIORITY_ERROR = 'Priority must be one or more of: ';

    private static final Map<String, String> PLURAL = new Map<String, String>{
        'Account' => 'Accounts', 'Contact' => 'Contacts', 'Opportunity' => 'Opportunities', 'Case' => 'Cases'
    };

    /* ---------- Custom Lightning Type data shape (c__record360Card) ---------- */

    /** The whole card: either one main record with related sections, or a list of matches. */
    public class Record360Card {
        @InvocableVariable(label='Status' description='OK, SEVERAL, LIST, NOT_FOUND or NEEDS_INPUT')
        public String status;
        @InvocableVariable(label='Message' description='Text shown when there is nothing to draw')
        public String message;
        @InvocableVariable(label='Object' description='Account, Contact, Opportunity or Case')
        public String objectName;
        @InvocableVariable(label='Main Record' description='The record that was shown, when status is OK')
        public Record360Row mainRecord;
        @InvocableVariable(label='Details' description='Field label and value pairs of the main record')
        public List<Record360Field> details;
        @InvocableVariable(label='Sections' description='Related records of the main record (status OK)')
        public List<Record360Section> sections;
        @InvocableVariable(label='Matches' description='Every matching record with its details (status SEVERAL)')
        public List<Record360Match> matches;
    }

    /** One matching record when several match: its linked name and all its detail fields. */
    public class Record360Match {
        @InvocableVariable(label='Record')
        public Record360Row record;
        @InvocableVariable(label='Details' description='Field label and value pairs of this record')
        public List<Record360Field> details;
    }

    /** One table: a heading, fixed column labels and one row per record. */
    public class Record360Section {
        @InvocableVariable(label='Title')
        public String title;
        @InvocableVariable(label='Object')
        public String objectName;
        @InvocableVariable(label='Count')
        public Integer recordCount;
        @InvocableVariable(label='Column Labels')
        public List<String> columns;
        @InvocableVariable(label='Rows')
        public List<Record360Row> rows;
    }

    /** One record: Id, display name (the link text), relative record URL and fixed column values. */
    public class Record360Row {
        @InvocableVariable(label='Record Id')
        public String recordId;
        @InvocableVariable(label='Name')
        public String name;
        @InvocableVariable(label='Record URL')
        public String url;
        @InvocableVariable(label='Values' description='Values for the columns after the name, in column order')
        public List<String> values;
    }

    /** One label/value pair in the main record's details. */
    public class Record360Field {
        @InvocableVariable(label='Label')
        public String label;
        @InvocableVariable(label='Value')
        public String value;
    }

    /* ---------- Invocable request / response (names match the agent action) ---------- */

    public class Request {
        @InvocableVariable(label='Object' description='Account, Contact, Opportunity or Case. Set by the agent action, not by the user.' required=true)
        public String objectName;
        @InvocableVariable(label='Record Id' description='15- or 18-character Id of the record. Leave blank to search instead.')
        public String recordId;
        @InvocableVariable(label='Search Term' description='Name, subject or case number the user gave. Used only when recordId is blank.')
        public String searchTerm;
        @InvocableVariable(label='Main Record Only' description='True to show only the record itself, without its related records. Set by the agent action, not by the user.')
        public Boolean mainRecordOnly;
        @InvocableVariable(label='List Status' description='Cases only: Open, Closed, In Progress (Working or Escalated) or All. When set, lists Cases instead of searching.')
        public String listStatus;
        @InvocableVariable(label='Related Only' description='Accounts only: Cases, Contacts or Opportunities to show just that related table under the Account name, without the Account details or other tables. Leave blank for the full card.')
        public String relatedOnly;
        @InvocableVariable(label='Sort By' description='Cases: Priority High to Low, Priority Low to High, Newest or Oldest. Contacts: Name A to Z, Name Z to A, Newest or Oldest. Opportunities: Amount High to Low, Amount Low to High, Close Date Soonest, Close Date Latest, Name A to Z, Name Z to A, Newest or Oldest. Leave blank for the default order.')
        public String sortBy;
        @InvocableVariable(label='Priority Filter' description='Cases only: one or more Case priorities, comma separated (for example High, or High, Medium). Only Cases with these priorities are shown and counted. Leave blank for every priority.')
        public String priorityFilter;
        @InvocableVariable(label='Only My Cases' description='Cases only, with List Status: true to list only Cases owned by the signed-in user.')
        public Boolean onlyMine;
    }

    public class Response {
        @InvocableVariable(label='Card' description='Structured result drawn by the result card')
        public Record360Card card;
        @InvocableVariable(label='Summary' description='Short text version of the result for the agent')
        public String summary;
        @InvocableVariable(label='Message' description='OK when a record was shown; otherwise what to tell or ask the user')
        public String message;
        @InvocableVariable(label='Match Count' description='How many records the user can see that match')
        public Integer matchCount;
        @InvocableVariable(label='Resolved Record Id' description='Id of the record that was shown')
        public String resolvedRecordId;
    }

    /*****************************************************************
    Purpose:  Runs the Record360_Get_<Object> Flow for each request and
              returns its result as a card plus a short text summary.
              Never throws: any error comes back as a NOT_FOUND card with
              a readable message.
    Parameters: requests - object name plus record Id or search term
    Returns:  one Response per request
    *****************************************************************/
    @InvocableMethod(label='Get Record 360 Card' description='Shows one Account, Contact, Opportunity or Case with its related records as a result card. Runs the Record 360 Flow for that object as the signed-in user. Read-only.' category='Information Agent')
    public static List<Response> getCard(List<Request> requests) {
        System.debug('Entering Record360CardService.getCard: ' + requests);
        List<Response> responses = new List<Response>();

        for (Request req : requests) {
            Response res;
            try {
                res = buildResponse(req);
            } catch (Exception e) {
                // Surface a readable failure instead of breaking the conversation.
                System.debug(LoggingLevel.ERROR, 'Record360CardService failed: ' + e.getMessage() + '\n' + e.getStackTraceString());
                res = messageResponse(req == null ? null : req.objectName, STATUS_NONE,
                    'The lookup could not be completed. Ask the user to try again.', 0);
            }
            responses.add(res);
        }

        System.debug('Exiting Record360CardService.getCard: ' + responses.size() + ' responses');
        return responses;
    }

    /** Runs the Flow for one request and builds its response. */
    private static Response buildResponse(Request req) {
        String objectName = req == null ? null : req.objectName;
        if (String.isBlank(objectName) || !SUPPORTED_OBJECTS.contains(objectName)) {
            return messageResponse(objectName, STATUS_NEEDS_INPUT, 'This action supports Account, Contact, Opportunity and Case only.', 0);
        }

        // Priority filter: blank = every priority; any unknown value is refused, never guessed.
        Set<String> priorities = priorityValues(req.priorityFilter);
        if (priorities != null && priorities.isEmpty()) {
            return messageResponse(objectName, STATUS_NEEDS_INPUT,
                PRIORITY_ERROR + String.join(new List<String>(priorityRank().keySet()), ', ') + '. Ask the user which priority they mean.', 0);
        }

        // A status list ("my open Cases") is not a search: it has its own Flow.
        if (CASE_OBJECT.equals(objectName) && String.isNotBlank(req.listStatus)) {
            return caseListResponse(req.listStatus, req.onlyMine == true, sortKey(req.sortBy), priorities);
        }

        // The Flow does every lookup; this class only reads its outputs.
        Map<String, Object> inputs = new Map<String, Object>{ 'recordId' => req.recordId, 'searchTerm' => req.searchTerm };
        Flow.Interview interview = Flow.Interview.createInterview(FLOW_PREFIX + objectName, inputs);
        interview.start();

        String flowMessage = (String) interview.getVariableValue('message');
        Decimal flowCount = (Decimal) interview.getVariableValue('matchCount');
        Integer matchCount = flowCount == null ? 0 : flowCount.intValue();
        SObject mainRecord = (SObject) interview.getVariableValue('varR_Main');

        if (STATUS_OK.equals(flowMessage) && mainRecord != null) {
            return mainRecordResponse(objectName, mainRecord, interview, req.mainRecordOnly == true, req.relatedOnly, sortKey(req.sortBy), priorities);
        }

        List<SObject> matches = toList(interview.getVariableValue('varR_Matches'));
        if (matchCount > 1 && !matches.isEmpty()) {
            return matchesResponse(objectName, matches, flowMessage, matchCount);
        }

        String status = (String.isBlank(req.recordId) && String.isBlank(req.searchTerm)) ? STATUS_NEEDS_INPUT : STATUS_NONE;
        return messageResponse(objectName, status, flowMessage, matchCount);
    }

    /** Card for one main record, with its related sections unless mainRecordOnly is true. */
    private static Response mainRecordResponse(String objectName, SObject mainRecord, Flow.Interview interview, Boolean mainRecordOnly, String relatedOnly, String sortKey, Set<String> priorities) {
        SObject visibleMain = stripOne(mainRecord);

        // "Cases for <Account>": only that related table, under the Account name, with no details.
        String onlySectionObject = ACCOUNT_OBJECT.equals(objectName) ? RELATED_ONLY.get(String.isBlank(relatedOnly) ? '' : relatedOnly.trim().toLowerCase()) : null;

        Record360Card card = newCard(objectName, STATUS_OK, 'OK');
        card.mainRecord = toRow(objectName, visibleMain);
        if (onlySectionObject == null) {
            card.details = toDetails(objectName, visibleMain);
        }

        List<String> summaryParts = new List<String>{ objectName.toUpperCase() + ': ' + rowText(card.mainRecord) };
        // Related records are shown for Accounts only. Contact, Opportunity and Case cards,
        // and mainRecordOnly cards (e.g. a Case just created), show the record alone.
        Boolean showRelated = !mainRecordOnly && ACCOUNT_OBJECT.equals(objectName);
        List<List<String>> relatedSections = showRelated ? RELATED.get(objectName) : new List<List<String>>();
        for (List<String> related : relatedSections) {
            if (onlySectionObject != null && !onlySectionObject.equals(related[1])) {
                continue;
            }
            List<SObject> records = toList(interview.getVariableValue(related[0]));
            String title = PLURAL.get(related[1]);
            // The priority filter applies to the Cases table only, before it is counted.
            if (CASE_OBJECT.equals(related[1]) && priorities != null) {
                records = filterByPriority(records, priorities);
                title = priorityText(priorities) + ' ' + title;
            }
            // Each table accepts only its own sort keys; others keep the Flow's order.
            if (sortKey != null && SORTS_FOR.get(related[1]).contains(sortKey)) {
                records = sortRows(records, sortKey);
                title += ' (' + SORT_LABELS.get(sortKey) + ')';
            }
            Record360Section section = toSection(related[1], title, records);
            card.sections.add(section);
            summaryParts.add(sectionText(section));
        }

        Response res = new Response();
        res.card = card;
        res.message = 'OK';
        res.matchCount = 1;
        res.resolvedRecordId = visibleMain.Id;
        res.summary = String.join(summaryParts, ' -- ');
        return res;
    }

    /** Card listing every matching record, each with its linked name and all its detail fields. */
    private static Response matchesResponse(String objectName, List<SObject> matches, String flowMessage, Integer matchCount) {
        Record360Card card = newCard(objectName, STATUS_SEVERAL, flowMessage);
        // Stripped once: the same visible records feed the card blocks and the agent summary.
        List<SObject> visible = strip(matches);
        for (SObject record : visible) {
            Record360Match match = new Record360Match();
            match.record = toRow(objectName, record);
            match.details = toDetails(objectName, record);
            card.matches.add(match);
        }
        Record360Section section = toSection(objectName, 'Matching ' + PLURAL.get(objectName), visible);

        Response res = new Response();
        res.card = card;
        res.message = 'Several ' + PLURAL.get(objectName) + ' match. The result card already shows every match to the user. Ask which one they mean and call again with that record Id.';
        res.matchCount = matchCount;
        res.summary = sectionText(section);
        return res;
    }

    /*****************************************************************
    Purpose:  Lists Cases by status group with Flow Record360_List_Cases
              (runs as the signed-in user, so sharing applies), newest
              first, as one block per Case. At most MAX_LIST_ROWS are drawn;
              the count covers every Case found.
    Parameters: listStatus - Open, Closed, In Progress or All (any case)
                onlyMine   - true for the user's own Cases only
                sortKey    - a SORT_* key, or null for newest first
                priorities - Case priorities to keep, or null for every priority
    Returns:  LIST card, or a message card when nothing is listed
    *****************************************************************/
    private static Response caseListResponse(String listStatus, Boolean onlyMine, String sortKey, Set<String> priorities) {
        String statusGroup = LIST_GROUPS.get(listStatus.trim().toLowerCase());
        if (statusGroup == null) {
            return messageResponse(CASE_OBJECT, STATUS_NEEDS_INPUT,
                'List Status must be Open, Closed, In Progress or All. Ask the user which Cases they want.', 0);
        }

        Flow.Interview interview = Flow.Interview.createInterview(LIST_FLOW,
            new Map<String, Object>{ 'statusGroup' => statusGroup, 'onlyMine' => onlyMine });
        interview.start();
        List<SObject> visible = strip(toList(interview.getVariableValue('varR_Matches')));
        // Filtered before counting, so the count is only the Cases with those priorities.
        if (priorities != null) {
            visible = filterByPriority(visible, priorities);
        }
        // Sorted before the row cap, so the card shows the first Cases in the asked order.
        if (sortKey != null && SORTS_FOR.get(CASE_OBJECT).contains(sortKey)) {
            visible = sortRows(visible, sortKey);
        } else {
            sortKey = null;
        }

        String scope = (onlyMine ? 'your ' : '') + (statusGroup == 'All' ? '' : statusGroup.toLowerCase() + ' ')
            + (priorities == null ? '' : priorityText(priorities) + ' ');
        String described = statusGroup == 'In Progress' ? ' (status Working or Escalated)' : '';
        if (visible.isEmpty()) {
            String none = onlyMine
                ? 'You have no ' + scope.removeStart('your ') + 'Cases' + described + '.'
                : 'There are no ' + scope + 'Cases' + described + ' that you can see.';
            return messageResponse(CASE_OBJECT, STATUS_NONE, none, 0);
        }

        Record360Card card = newCard(CASE_OBJECT, STATUS_LIST, '');
        List<SObject> shown = new List<SObject>();
        for (SObject record : visible) {
            if (shown.size() == MAX_LIST_ROWS) {
                break;
            }
            shown.add(record);
            Record360Match match = new Record360Match();
            match.record = toRow(CASE_OBJECT, record);
            match.details = toDetails(CASE_OBJECT, record);
            card.matches.add(match);
        }
        // Reads "You have 3 open Cases" for the user's own, "There are 3 open Cases you can see" otherwise.
        String plain = scope.removeStart('your ');
        String noun = visible.size() == 1 ? 'Case' : 'Cases';
        String countText = onlyMine
            ? 'You have ' + visible.size() + ' ' + plain + noun + described
            : (visible.size() == 1 ? 'There is ' : 'There are ') + visible.size() + ' ' + plain + noun + described + ' you can see';
        String orderText = sortKey == null ? '' : ', sorted by ' + SORT_LABELS.get(sortKey);
        String shownText = visible.size() > shown.size()
            ? ' The card shows the first ' + shown.size() + (sortKey == null ? ' (newest)' : '') + '.' : '';
        card.message = countText + orderText + '.' + shownText;

        Response res = new Response();
        res.card = card;
        res.message = 'LIST: ' + countText + orderText + '.' + shownText
            + ' The result card already lists them. Tell the user the count in one sentence; do not ask which one they mean.';
        res.matchCount = visible.size();
        res.summary = sectionText(toSection(CASE_OBJECT, 'Listed Cases', shown));
        return res;
    }

    /** Sort key for a sortBy value; null when blank or not recognised (default order kept). */
    private static String sortKey(String sortBy) {
        if (String.isBlank(sortBy)) {
            return null;
        }
        return SORT_KEYS.get(sortBy.trim().toLowerCase().replaceAll('[\\s_-]+', ' '));
    }

    /*****************************************************************
    Purpose:  Reads the priorityFilter input against the org's Case
              Priority picklist (any case, comma or "and" separated).
    Parameters: priorityFilter - for example "High" or "High, Medium"
    Returns:  null when blank (no filter); an empty set when any value
              is not a Priority (the caller asks the user); otherwise the
              picklist values to keep
    *****************************************************************/
    private static Set<String> priorityValues(String priorityFilter) {
        if (String.isBlank(priorityFilter)) {
            return null;
        }
        Map<String, String> byLowerCase = new Map<String, String>();
        for (String value : priorityRank().keySet()) {
            byLowerCase.put(value.toLowerCase(), value);
        }
        Set<String> values = new Set<String>();
        for (String part : priorityFilter.toLowerCase().replace(' and ', ',').replace(' or ', ',').split('[,;/]')) {
            String word = part.trim().removeEnd(' priority').trim();
            if (String.isBlank(word)) {
                continue;
            }
            if (!byLowerCase.containsKey(word)) {
                return new Set<String>();
            }
            values.add(byLowerCase.get(word));
        }
        return values;
    }

    /** Cases whose Priority is one of the given values, in their current order. */
    private static List<SObject> filterByPriority(List<SObject> records, Set<String> priorities) {
        List<SObject> kept = new List<SObject>();
        for (SObject record : records) {
            Object priority = record.getPopulatedFieldsAsMap().get('Priority');
            if (priority != null && priorities.contains(String.valueOf(priority))) {
                kept.add(record);
            }
        }
        return kept;
    }

    /** "High priority" or "High or Medium priority", in picklist order. */
    private static String priorityText(Set<String> priorities) {
        List<String> ordered = new List<String>();
        for (String value : priorityRank().keySet()) {
            if (priorities.contains(value)) {
                ordered.add(value);
            }
        }
        return String.join(ordered, ' or ') + ' priority';
    }

    /*****************************************************************
    Purpose:  Re-orders records in memory (no query). Priority rank
              follows the org's Priority picklist order (first value =
              highest). Blank values go last in every direction. Newest /
              Oldest use Created Date when the record has it, otherwise the
              Flow's order (the Flows return records oldest first). Final
              ties keep the Flow's order.
    Parameters: records - records from the Flow; sortKey - a SORT_* key
    Returns:  a new sorted list
    *****************************************************************/
    private static List<SObject> sortRows(List<SObject> records, String sortKey) {
        Map<String, Integer> rank = priorityRank();
        List<RowSortItem> items = new List<RowSortItem>();
        for (SObject record : records) {
            items.add(new RowSortItem(record, sortKey, rank, items.size()));
        }
        items.sort();
        List<SObject> sorted = new List<SObject>();
        for (RowSortItem item : items) {
            sorted.add(item.record);
        }
        return sorted;
    }

    /** Priority value => position in the picklist (0 = highest). */
    private static Map<String, Integer> priorityRank() {
        Map<String, Integer> rank = new Map<String, Integer>();
        for (Schema.PicklistEntry entry : Case.Priority.getDescribe().getPicklistValues()) {
            rank.put(entry.getValue(), rank.size());
        }
        return rank;
    }

    /** One record with its sort order; compareTo returns a negative number when this comes first. */
    private class RowSortItem implements Comparable {
        private final SObject record;
        private final String sortKey;
        private final Integer position;
        private final Integer priorityPosition;
        private final Long createdTime;
        private final Object sortValue;

        RowSortItem(SObject record, String sortKey, Map<String, Integer> rank, Integer position) {
            this.record = record;
            this.sortKey = sortKey;
            this.position = position;
            Map<String, Object> fields = record.getPopulatedFieldsAsMap();
            Object priority = fields.get('Priority');
            this.priorityPosition = priority == null ? null : rank.get(String.valueOf(priority));
            Object created = fields.get('CreatedDate');
            this.createdTime = created == null ? null : ((Datetime) created).getTime();
            String field = SORT_FIELDS.get(sortKey);
            Object value = field == null ? null : fields.get(field);
            // Names compare without regard to case.
            this.sortValue = value instanceof String ? (Object) ((String) value).toLowerCase() : value;
        }

        public Integer compareTo(Object other) {
            RowSortItem that = (RowSortItem) other;
            Integer result = 0;
            if (sortKey == SORT_PRIORITY_DESC || sortKey == SORT_PRIORITY_ASC) {
                result = compareValues(priorityPosition, that.priorityPosition, sortKey == SORT_PRIORITY_ASC);
                if (result == 0) {
                    result = compareCreated(that, true);
                }
            } else if (sortKey == SORT_NEWEST || sortKey == SORT_OLDEST) {
                result = compareCreated(that, sortKey == SORT_NEWEST);
            } else {
                result = compareValues(sortValue, that.sortValue, DESCENDING_SORTS.contains(sortKey));
            }
            return result != 0 ? result : position - that.position;
        }

        /** By Created Date, or by Flow position (oldest first) when either record lacks it. */
        private Integer compareCreated(RowSortItem that, Boolean newestFirst) {
            Integer oldestFirst;
            if (createdTime != null && that.createdTime != null) {
                oldestFirst = createdTime == that.createdTime ? 0 : (createdTime < that.createdTime ? -1 : 1);
            } else {
                oldestFirst = position - that.position;
            }
            return newestFirst ? -oldestFirst : oldestFirst;
        }
    }

    /** Compares two values of the same type; blanks always go last. */
    private static Integer compareValues(Object left, Object right, Boolean descending) {
        if (left == null && right == null) {
            return 0;
        }
        if (left == null) {
            return 1;
        }
        if (right == null) {
            return -1;
        }
        Integer result;
        if (left instanceof Integer) {
            result = (Integer) left - (Integer) right;
        } else if (left instanceof Decimal) {
            Decimal l = (Decimal) left;
            Decimal r = (Decimal) right;
            result = l == r ? 0 : (l < r ? -1 : 1);
        } else if (left instanceof Date) {
            Date l = (Date) left;
            Date r = (Date) right;
            result = l == r ? 0 : (l < r ? -1 : 1);
        } else {
            String l = String.valueOf(left);
            String r = String.valueOf(right);
            result = l == r ? 0 : (l < r ? -1 : 1);
        }
        return descending ? -result : result;
    }

    /** Card and response that only carry a message (no input, nothing found, error). */
    private static Response messageResponse(String objectName, String status, String message, Integer matchCount) {
        Response res = new Response();
        res.card = newCard(objectName, status, message);
        res.message = message;
        res.matchCount = matchCount;
        res.summary = '';
        return res;
    }

    private static Record360Card newCard(String objectName, String status, String message) {
        Record360Card card = new Record360Card();
        card.objectName = objectName;
        card.status = status;
        card.message = message;
        card.details = new List<Record360Field>();
        card.sections = new List<Record360Section>();
        card.matches = new List<Record360Match>();
        return card;
    }

    /** Detail label/value pairs of one record, in the object's fixed detail order. */
    private static List<Record360Field> toDetails(String objectName, SObject record) {
        List<Record360Field> details = new List<Record360Field>();
        for (List<String> detail : DETAIL_FIELDS.get(objectName)) {
            Record360Field field = new Record360Field();
            field.label = detail[0];
            field.value = readValue(record, detail[1]);
            details.add(field);
        }
        return details;
    }

    /** One section with fixed columns; records are stripped of unreadable fields first. */
    private static Record360Section toSection(String objectName, String title, List<SObject> records) {
        List<SObject> visible = strip(records);
        Record360Section section = new Record360Section();
        section.objectName = objectName;
        section.title = title;
        section.recordCount = visible.size();
        section.columns = COLUMN_LABELS.get(objectName);
        section.rows = new List<Record360Row>();
        for (SObject record : visible) {
            section.rows.add(toRow(objectName, record));
        }
        return section;
    }

    /** One row: name (Case number for Cases), relative record URL and the fixed column values. */
    private static Record360Row toRow(String objectName, SObject record) {
        Record360Row row = new Record360Row();
        row.recordId = record.Id;
        row.name = readValue(record, objectName == 'Case' ? 'CaseNumber' : 'Name');
        // Relative URL: no hardcoded instance; the renderer navigates with the record Id.
        row.url = '/lightning/r/' + objectName + '/' + record.Id + '/view';
        row.values = new List<String>();
        for (String fieldName : COLUMN_FIELDS.get(objectName)) {
            row.values.add(readValue(record, fieldName));
        }
        return row;
    }

    /** Reads a field as display text; blank, missing or unreadable values show as "-". */
    private static String readValue(SObject record, String fieldName) {
        if (record == null || !record.getPopulatedFieldsAsMap().containsKey(fieldName)) {
            return BLANK;
        }
        Object value = record.get(fieldName);
        if (value == null) {
            return BLANK;
        }
        if (value instanceof Date) {
            return ((Date) value).format();
        }
        if (value instanceof Datetime) {
            return ((Datetime) value).format();
        }
        String text = String.valueOf(value);
        return String.isBlank(text) ? BLANK : text;
    }

    /** Removes fields the running user cannot read (field-level security). */
    private static List<SObject> strip(List<SObject> records) {
        if (records == null || records.isEmpty()) {
            return new List<SObject>();
        }
        return Security.stripInaccessible(AccessType.READABLE, records).getRecords();
    }

    private static SObject stripOne(SObject record) {
        return strip(new List<SObject>{ record })[0];
    }

    /** Flow record collection output as a list (null-safe). */
    private static List<SObject> toList(Object flowValue) {
        if (flowValue == null) {
            return new List<SObject>();
        }
        return (List<SObject>) flowValue;
    }

    private static String rowText(Record360Row row) {
        return '{' + row.name + '; ' + String.join(row.values, '; ') + '; Id: ' + row.recordId + '}';
    }

    private static String sectionText(Record360Section section) {
        List<String> rows = new List<String>();
        for (Record360Row row : section.rows) {
            rows.add(rowText(row));
        }
        return section.title.toUpperCase() + ' (' + section.recordCount + '): ' + String.join(rows, ' ');
    }
}
/*****************************************************************
Name:          Record360CardServiceTest
============================================================
Purpose:       Tests Record360CardService against the real
               Record360_Get_<Object> Flows using test data only
               (no SeeAllData). Covers one record with related records
               for all four objects, several matches, no match, no
               input, an unsupported object and a bulk call.
============================================================
History
-------
VERSION  AUTHOR                 DATE         DETAIL    DESCRIPTION
1.0      Revecast Orchestrate   08/12/2026   Created   Information Agent result card
1.1      Revecast Orchestrate   22/12/2026   Changed   Case lists by status group and owner
1.2      Revecast Orchestrate   23/12/2026   Changed   Account relatedOnly: one related table only
1.3      Revecast Orchestrate   23/12/2026   Changed   priorityFilter on Case tables and lists; sortBy on
                                                       Contact and Opportunity tables
*****************************************************************/
@IsTest
private class Record360CardServiceTest {

    private static final String ACCOUNT_NAME = 'Zephyr Test Holdings';

    // Test data: one Account with a Contact, an Opportunity (with contact role) and a Case,
    // plus a second Account whose name also contains "Zephyr" for the several-matches path.
    @TestSetup
    static void makeData() {
        Account acct = new Account(Name = ACCOUNT_NAME, Industry = 'Technology', Phone = '555-0100');
        Account other = new Account(Name = 'Zephyr Other Group');
        insert new List<Account>{ acct, other };

        Contact con = new Contact(FirstName = 'Nora', LastName = 'Quillfeather', Title = 'CIO', Email = 'nora@example.com', AccountId = acct.Id);
        insert con;

        Opportunity opp = new Opportunity(Name = 'Zephyr Expansion', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), Amount = 5000, AccountId = acct.Id);
        insert opp;
        insert new OpportunityContactRole(OpportunityId = opp.Id, ContactId = con.Id, Role = 'Decision Maker');

        insert new Case(Subject = 'Zephyr portal outage', Description = 'Portal down for all users', Status = 'New', Priority = 'High', AccountId = acct.Id, ContactId = con.Id);
    }

    private static Record360CardService.Response run(String objectName, String recordId, String searchTerm) {
        Record360CardService.Request req = new Record360CardService.Request();
        req.objectName = objectName;
        req.recordId = recordId;
        req.searchTerm = searchTerm;
        return Record360CardService.getCard(new List<Record360CardService.Request>{ req })[0];
    }

    private static Record360CardService.Record360Section section(Record360CardService.Response res, String title) {
        for (Record360CardService.Record360Section s : res.card.sections) {
            if (s.title == title) {
                return s;
            }
        }
        return null;
    }

    // Account by Id: main record, details and all three related sections with fixed columns and links.
    @IsTest
    static void accountByIdShowsRelatedRecords() {
        Account acct = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME];
        Test.startTest();
        Record360CardService.Response res = run('Account', acct.Id, null);
        Test.stopTest();

        Assert.areEqual('OK', res.message, 'Account should be found');
        Assert.areEqual('OK', res.card.status, 'Card status should be OK');
        Assert.areEqual(ACCOUNT_NAME, res.card.mainRecord.name, 'Main record name');
        Assert.areEqual('/lightning/r/Account/' + acct.Id + '/view', res.card.mainRecord.url, 'Relative link to the Account');
        Assert.areEqual(3, res.card.sections.size(), 'Contacts, Opportunities and Cases sections');
        Assert.areEqual(1, section(res, 'Contacts').recordCount, 'One Contact');
        Assert.areEqual(4, section(res, 'Contacts').columns.size(), 'Contact columns: Name, Title, Email, Phone');
        Assert.areEqual(3, section(res, 'Contacts').rows[0].values.size(), 'One value per column after the name');
        Assert.areEqual(1, section(res, 'Opportunities').recordCount, 'One Opportunity');
        Assert.areEqual(1, section(res, 'Cases').recordCount, 'One Case');
        Assert.areEqual(acct.Id, res.resolvedRecordId, 'Resolved Id');
        Assert.isTrue(res.summary.contains(ACCOUNT_NAME), 'Summary names the Account');
    }

    // Related only (e.g. "cases for <Account>"): Account name, no details, only the asked-for table.
    // Plural, singular and any casing are accepted; an unknown value falls back to the full card.
    @IsTest
    static void accountRelatedOnlyShowsOneTable() {
        Account acct = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME];
        List<Record360CardService.Request> reqs = new List<Record360CardService.Request>();
        for (String related : new List<String>{ 'Cases', 'contact', ' OPPORTUNITIES ', 'Invoices' }) {
            Record360CardService.Request req = new Record360CardService.Request();
            req.objectName = 'Account';
            req.recordId = acct.Id;
            req.relatedOnly = related;
            reqs.add(req);
        }
        Test.startTest();
        List<Record360CardService.Response> res = Record360CardService.getCard(reqs);
        Test.stopTest();

        List<String> expected = new List<String>{ 'Cases', 'Contacts', 'Opportunities' };
        for (Integer i = 0; i < expected.size(); i++) {
            Assert.areEqual('OK', res[i].card.status, 'Account found');
            Assert.areEqual(ACCOUNT_NAME, res[i].card.mainRecord.name, 'Account name is the heading');
            Assert.areEqual(0, res[i].card.details.size(), 'No Account details');
            Assert.areEqual(1, res[i].card.sections.size(), 'Only one related table');
            Assert.areEqual(expected[i], res[i].card.sections[0].title, 'The asked-for table');
            Assert.areEqual(1, res[i].card.sections[0].recordCount, 'Its one record');
        }
        Assert.areEqual(3, res[3].card.sections.size(), 'Unknown value: full card with all three tables');
        Assert.isFalse(res[3].card.details.isEmpty(), 'Unknown value: Account details shown');
    }

    // Related only is ignored for other objects: a Contact still shows alone.
    @IsTest
    static void relatedOnlyIgnoredForContact() {
        Contact con = [SELECT Id FROM Contact WHERE LastName = 'Quillfeather'];
        Record360CardService.Request req = new Record360CardService.Request();
        req.objectName = 'Contact';
        req.recordId = con.Id;
        req.relatedOnly = 'Cases';
        Test.startTest();
        Record360CardService.Response res = Record360CardService.getCard(new List<Record360CardService.Request>{ req })[0];
        Test.stopTest();

        Assert.areEqual('OK', res.card.status, 'Contact found');
        Assert.areEqual(0, res.card.sections.size(), 'No related sections for a Contact');
        Assert.isFalse(res.card.details.isEmpty(), 'Contact details shown');
    }

    // Contact by search: the Contact is shown alone, with no related sections.
    @IsTest
    static void contactBySearchShowsRecordOnly() {
        Test.startTest();
        Record360CardService.Response res = run('Contact', null, 'Quillfeather');
        Test.stopTest();

        Assert.areEqual('OK', res.card.status, 'Single match goes straight to the record');
        Assert.areEqual('Nora Quillfeather', res.card.mainRecord.name, 'Contact name');
        Assert.areEqual(0, res.card.sections.size(), 'No related sections for a Contact');
        Assert.isFalse(res.summary.contains(' -- '), 'Summary has no related sections');
    }

    // Opportunity by search: the Opportunity is shown alone, with no related sections.
    @IsTest
    static void opportunityBySearchShowsRecordOnly() {
        Test.startTest();
        Record360CardService.Response res = run('Opportunity', null, 'Zephyr Expansion');
        Test.stopTest();

        Assert.areEqual('OK', res.card.status, 'Opportunity found');
        Assert.areEqual(0, res.card.sections.size(), 'No related sections for an Opportunity');
        Assert.areEqual('Prospecting', res.card.mainRecord.values[0], 'Stage is the first column value');
    }

    // Case by search: name is the Case number; no related sections; Description shown.
    @IsTest
    static void caseBySearchShowsRecordOnly() {
        Case c = [SELECT Id, CaseNumber FROM Case WHERE Subject = 'Zephyr portal outage'];
        Test.startTest();
        Record360CardService.Response res = run('Case', null, 'portal outage');
        Test.stopTest();

        Assert.areEqual('OK', res.card.status, 'Case found');
        Assert.areEqual(c.CaseNumber, res.card.mainRecord.name, 'Case number is the link text');
        Assert.areEqual(0, res.card.sections.size(), 'No related sections for a Case');
        Assert.areEqual('Description', res.card.details[3].label, 'Description replaces Origin');
        Assert.areEqual('Portal down for all users', res.card.details[3].value, 'Description value shown');
    }

    // Main record only (new Case card): details are shown, no related sections.
    @IsTest
    static void mainRecordOnlyHidesRelatedSections() {
        Case c = [SELECT Id, CaseNumber FROM Case WHERE Subject = 'Zephyr portal outage'];
        Record360CardService.Request req = new Record360CardService.Request();
        req.objectName = 'Case';
        req.recordId = c.Id;
        req.mainRecordOnly = true;
        Test.startTest();
        Record360CardService.Response res = Record360CardService.getCard(new List<Record360CardService.Request>{ req })[0];
        Test.stopTest();

        Assert.areEqual('OK', res.card.status, 'Case found');
        Assert.areEqual(c.CaseNumber, res.card.mainRecord.name, 'Case number is the link text');
        Assert.areEqual(0, res.card.sections.size(), 'No related sections');
        for (Record360CardService.Record360Field f : res.card.details) {
            Assert.areNotEqual('Origin', f.label, 'Origin is not shown');
        }
    }

    // Several matches: one block per match, each with its linked name and all ten Account detail fields.
    @IsTest
    static void severalMatchesListedWithDetails() {
        Test.startTest();
        Record360CardService.Response res = run('Account', null, 'Zephyr');
        Test.stopTest();

        Assert.areEqual('SEVERAL', res.card.status, 'Several Accounts match');
        Assert.areEqual(2, res.matchCount, 'Two matches');
        Assert.areEqual(0, res.card.sections.size(), 'No related sections until one is chosen');
        Assert.areEqual(2, res.card.matches.size(), 'One block per match');
        Account other = [SELECT Id FROM Account WHERE Name = 'Zephyr Other Group'];
        for (Record360CardService.Record360Match match : res.card.matches) {
            Assert.areEqual(10, match.details.size(), 'All Account detail fields for every match');
            Assert.isTrue(match.record.url.endsWith('/' + match.record.recordId + '/view'), 'Name links to the record');
            if (match.record.recordId == other.Id) {
                Assert.areEqual('Industry', match.details[1].label, 'Industry is the second detail');
                Assert.areEqual('-', match.details[1].value, 'Blank Industry shows as -');
            }
        }
        Assert.isTrue(res.summary.contains(other.Id), 'Summary keeps every match Id for the agent');
    }

    // No match and no input return a message card and no records.
    @IsTest
    static void noMatchAndNoInputReturnMessages() {
        Test.startTest();
        Record360CardService.Response none = run('Account', null, 'zzz-no-such-account');
        Record360CardService.Response empty = run('Account', null, null);
        Test.stopTest();

        Assert.areEqual('NOT_FOUND', none.card.status, 'Nothing matches');
        Assert.areEqual(0, none.matchCount, 'Zero matches');
        Assert.areEqual('NEEDS_INPUT', empty.card.status, 'Nothing provided');
        Assert.isTrue(empty.card.sections.isEmpty(), 'No records shown');
    }

    // Unsupported object is refused without running any Flow.
    @IsTest
    static void unsupportedObjectRefused() {
        Test.startTest();
        Record360CardService.Response res = run('Lead', null, 'Anyone');
        Test.stopTest();

        Assert.areEqual('NEEDS_INPUT', res.card.status, 'Lead is not supported');
        Assert.isTrue(res.message.contains('Account, Contact, Opportunity and Case'), 'Explains what is supported');
    }

    // Bulk: 20 requests in one call each return their own response.
    @IsTest
    static void bulkRequests() {
        Account acct = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME];
        List<Record360CardService.Request> requests = new List<Record360CardService.Request>();
        for (Integer i = 0; i < 20; i++) {
            Record360CardService.Request req = new Record360CardService.Request();
            req.objectName = 'Account';
            req.recordId = acct.Id;
            requests.add(req);
        }
        Test.startTest();
        List<Record360CardService.Response> responses = Record360CardService.getCard(requests);
        Test.stopTest();

        Assert.areEqual(20, responses.size(), 'One response per request');
        for (Record360CardService.Response res : responses) {
            Assert.areEqual('OK', res.card.status, 'Every request finds the Account');
        }
    }

    // A null request does not throw; it comes back as a message.
    @IsTest
    static void nullRequestHandled() {
        Test.startTest();
        List<Record360CardService.Response> responses = Record360CardService.getCard(new List<Record360CardService.Request>{ null });
        Test.stopTest();

        Assert.areEqual(1, responses.size(), 'One response');
        Assert.areEqual('NEEDS_INPUT', responses[0].card.status, 'Null request asks for input');
    }

    /* ---------- Case lists (Flow Record360_List_Cases) ---------- */

    private static Record360CardService.Response runList(String listStatus, Boolean onlyMine) {
        Record360CardService.Request req = new Record360CardService.Request();
        req.objectName = 'Case';
        req.listStatus = listStatus;
        req.onlyMine = onlyMine;
        return Record360CardService.getCard(new List<Record360CardService.Request>{ req })[0];
    }

    // Adds a Working, an Escalated and a Closed Case for the running user, and one open
    // Case owned by a Case queue (not the running user). With the setup Case (New) that is
    // 4 open Cases in total, 3 of them the user's own.
    private static void addListCases() {
        Group caseQueue = new Group(Name = 'R360 Test Queue', Type = 'Queue');
        // Setup objects in their own context, to avoid mixed DML with the Cases.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert caseQueue;
            insert new QueueSobject(QueueId = caseQueue.Id, SobjectType = 'Case');
        }
        insert new List<Case>{
            new Case(Subject = 'List working', Status = 'Working', Priority = 'Medium'),
            new Case(Subject = 'List escalated', Status = 'Escalated', Priority = 'High'),
            new Case(Subject = 'List closed', Status = 'Closed', Priority = 'Low'),
            new Case(Subject = 'List queue owned', Status = 'New', Priority = 'Low', OwnerId = caseQueue.Id)
        };
    }

    // Open Cases: all visible vs only mine; the queue-owned Case is left out of "mine".
    @IsTest
    static void openCasesListedForAllAndMine() {
        addListCases();
        Test.startTest();
        Record360CardService.Response all = runList('open', false);
        Record360CardService.Response mine = runList('Open', true);
        Test.stopTest();
        System.assertEquals('LIST', all.card.status, 'A list card is returned');
        System.assertEquals(4, all.matchCount, 'Every open Case the user can see');
        System.assertEquals(4, all.card.matches.size(), 'One block per Case');
        System.assertEquals(3, mine.matchCount, 'The queue-owned Case is not the user\'s own');
        System.assert(mine.message.startsWith('LIST: You have 3 open Cases'), mine.message);
        System.assertEquals('Case', mine.card.objectName, 'Cards are Case cards');
        System.assert(mine.card.matches[0].record.url.startsWith('/lightning/r/Case/'), 'Relative record link');
    }

    // In Progress means Working or Escalated; Closed and All also work.
    @IsTest
    static void inProgressClosedAndAllGroups() {
        addListCases();
        Test.startTest();
        Record360CardService.Response inProgress = runList('In Progress', true);
        Record360CardService.Response closed = runList('Closed', true);
        Record360CardService.Response allCases = runList('All', false);
        Test.stopTest();
        System.assertEquals(2, inProgress.matchCount, 'Working + Escalated');
        for (Record360CardService.Record360Match m : inProgress.card.matches) {
            System.assert(m.record.values[1] == 'Working' || m.record.values[1] == 'Escalated', m.record.values[1]);
        }
        System.assert(inProgress.message.contains('Working or Escalated'), inProgress.message);
        System.assertEquals(1, closed.matchCount, 'One closed Case');
        System.assertEquals(5, allCases.matchCount, 'Every Case');
    }

    // Bulk: more Cases than the card shows; the count still covers all of them.
    @IsTest
    static void listCapsRowsButCountsAll() {
        List<Case> cases = new List<Case>();
        for (Integer i = 0; i < 25; i++) {
            cases.add(new Case(Subject = 'Bulk working ' + i, Status = 'Working', Priority = 'Low'));
        }
        insert cases;
        Test.startTest();
        Record360CardService.Response res = runList('In Progress', false);
        Test.stopTest();
        System.assertEquals(25, res.matchCount, 'All 25 counted');
        System.assertEquals(20, res.card.matches.size(), 'At most 20 drawn');
        System.assert(res.card.message.contains('shows the first 20 (newest)'), res.card.message);
    }

    // No matching Cases: a message card that says so; an unknown status asks again.
    @IsTest
    static void emptyListAndUnknownStatus() {
        Test.startTest();
        Record360CardService.Response none = runList('Closed', true);
        Record360CardService.Response unknown = runList('Pending', true);
        Test.stopTest();
        System.assertEquals('NOT_FOUND', none.card.status, 'Nothing listed');
        System.assertEquals('You have no closed Cases.', none.message, none.message);
        System.assertEquals(0, none.matchCount, 'Zero Cases');
        System.assertEquals('NEEDS_INPUT', unknown.card.status, 'Unknown status group');
    }

    /* ---------- Case sorting (sortBy) ---------- */

    private static Record360CardService.Response runSorted(String listStatus, String relatedOnlyAccount, String sortBy) {
        Record360CardService.Request req = new Record360CardService.Request();
        req.sortBy = sortBy;
        if (relatedOnlyAccount != null) {
            req.objectName = 'Account';
            req.searchTerm = relatedOnlyAccount;
            req.relatedOnly = 'Cases';
        } else {
            req.objectName = 'Case';
            req.listStatus = listStatus;
            req.onlyMine = false;
        }
        return Record360CardService.getCard(new List<Record360CardService.Request>{ req })[0];
    }

    private static List<String> priorities(List<Record360CardService.Record360Row> rows) {
        List<String> values = new List<String>();
        for (Record360CardService.Record360Row row : rows) {
            values.add(row.values[2]);
        }
        return values;
    }

    // "Cases for <Account> high to low": the Cases table is ordered by Priority and says so in its title.
    @IsTest
    static void accountCasesSortedByPriority() {
        Account acct = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME];
        insert new List<Case>{
            new Case(Subject = 'Zephyr low', Status = 'New', Priority = 'Low', AccountId = acct.Id),
            new Case(Subject = 'Zephyr medium', Status = 'New', Priority = 'Medium', AccountId = acct.Id)
        };
        Test.startTest();
        Record360CardService.Response highFirst = runSorted(null, ACCOUNT_NAME, 'Priority High to Low');
        Record360CardService.Response lowFirst = runSorted(null, ACCOUNT_NAME, 'priority_low_to_high');
        Record360CardService.Response plain = runSorted(null, ACCOUNT_NAME, null);
        Test.stopTest();
        Assert.areEqual(1, highFirst.card.sections.size(), 'Cases table only');
        Assert.areEqual('Cases (priority, high to low)', highFirst.card.sections[0].title, 'Title names the order');
        Assert.areEqual(new List<String>{ 'High', 'Medium', 'Low' }, priorities(highFirst.card.sections[0].rows), 'High to low');
        Assert.areEqual(new List<String>{ 'Low', 'Medium', 'High' }, priorities(lowFirst.card.sections[0].rows), 'Low to high');
        Assert.areEqual('Cases', plain.card.sections[0].title, 'No sortBy keeps the plain title');
    }

    // Lists sorted by Priority (ties newest first), by Created Date both ways; the message names the order.
    @IsTest
    static void listSortedByPriorityAndDate() {
        addListCases();
        // Spread the open Cases over known dates: the setup Case is the oldest.
        Integer daysAgo = 10;
        for (Case c : [SELECT Id FROM Case WHERE Status != 'Closed' ORDER BY Subject]) {
            Test.setCreatedDate(c.Id, Datetime.now().addDays(-daysAgo));
            daysAgo--;
        }
        Case oldest = [SELECT Id FROM Case WHERE Subject = 'Zephyr portal outage'];
        Test.setCreatedDate(oldest.Id, Datetime.now().addDays(-30));
        Test.startTest();
        Record360CardService.Response byPriority = runSorted('Open', null, 'Priority High to Low');
        Record360CardService.Response byOldest = runSorted('Open', null, 'Oldest');
        Record360CardService.Response byNewest = runSorted('Open', null, 'newest first');
        Test.stopTest();
        List<String> order = new List<String>();
        for (Record360CardService.Record360Match m : byPriority.card.matches) {
            order.add(m.record.values[2]);
        }
        Assert.areEqual(new List<String>{ 'High', 'High', 'Medium', 'Low' }, order, 'High to low');
        Assert.isTrue(byPriority.card.message.contains('sorted by priority, high to low'), byPriority.card.message);
        Assert.areEqual(oldest.Id, byOldest.card.matches[0].record.recordId, 'Oldest first');
        Assert.areNotEqual(oldest.Id, byNewest.card.matches[0].record.recordId, 'Newest first');
        Assert.areEqual(oldest.Id, byNewest.card.matches[byNewest.card.matches.size() - 1].record.recordId, 'Oldest last when newest first');
    }

    // An unrecognised sortBy is ignored: default order and no sort wording.
    @IsTest
    static void unknownSortKeepsDefault() {
        addListCases();
        Test.startTest();
        Record360CardService.Response res = runSorted('Open', null, 'alphabetical');
        Test.stopTest();
        Assert.areEqual(4, res.matchCount, 'Same Cases listed');
        Assert.isFalse(res.card.message.contains('sorted by'), res.card.message);
    }

    /* ---------- Priority filter (priorityFilter) ---------- */

    private static Record360CardService.Response runFiltered(String listStatus, String relatedOnlyAccount, String priorityFilter, String sortBy) {
        Record360CardService.Request req = new Record360CardService.Request();
        req.priorityFilter = priorityFilter;
        req.sortBy = sortBy;
        if (relatedOnlyAccount != null) {
            req.objectName = 'Account';
            req.searchTerm = relatedOnlyAccount;
            req.relatedOnly = 'Cases';
        } else {
            req.objectName = 'Case';
            req.listStatus = listStatus;
            req.onlyMine = false;
        }
        return Record360CardService.getCard(new List<Record360CardService.Request>{ req })[0];
    }

    // "High priority Cases for <Account>": only those Cases are shown and counted; several values and
    // any casing are accepted, and the filter works together with sortBy.
    @IsTest
    static void accountCasesFilteredByPriority() {
        Account acct = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME];
        insert new List<Case>{
            new Case(Subject = 'Zephyr low', Status = 'New', Priority = 'Low', AccountId = acct.Id),
            new Case(Subject = 'Zephyr medium', Status = 'New', Priority = 'Medium', AccountId = acct.Id)
        };
        Test.startTest();
        Record360CardService.Response high = runFiltered(null, ACCOUNT_NAME, 'high', null);
        Record360CardService.Response two = runFiltered(null, ACCOUNT_NAME, 'Low and High priority', 'Priority Low to High');
        Test.stopTest();
        Assert.areEqual(1, high.card.sections[0].recordCount, 'Only the High Case is counted');
        Assert.areEqual('High priority Cases', high.card.sections[0].title, 'Title names the filter');
        Assert.areEqual(new List<String>{ 'High' }, priorities(high.card.sections[0].rows), 'Only High rows');
        Assert.areEqual(2, two.card.sections[0].recordCount, 'High and Low Cases');
        Assert.areEqual('High or Low priority Cases (priority, low to high)', two.card.sections[0].title, 'Filter and order in title');
        Assert.areEqual(new List<String>{ 'Low', 'High' }, priorities(two.card.sections[0].rows), 'Filtered, then sorted');
    }

    // Lists: the filter applies before counting, and the count wording names it.
    @IsTest
    static void listFilteredByPriority() {
        addListCases();
        Test.startTest();
        Record360CardService.Response res = runFiltered('Open', null, 'High', null);
        Record360CardService.Response none = runFiltered('Closed', null, 'High', null);
        Test.stopTest();
        Assert.areEqual(2, res.matchCount, 'Setup Case and the escalated Case are High');
        Assert.areEqual(2, res.card.matches.size(), 'Two High Cases drawn');
        Assert.isTrue(res.card.message.contains('2 open High priority Cases'), res.card.message);
        Assert.areEqual('NOT_FOUND', none.card.status, 'No closed High Case');
        Assert.isTrue(none.message.contains('closed High priority Cases'), none.message);
    }

    // A value that is not a Case priority is refused with the valid values, never guessed.
    @IsTest
    static void unknownPriorityRefused() {
        Test.startTest();
        Record360CardService.Response res = runFiltered('Open', null, 'High, Urgent', null);
        Test.stopTest();
        Assert.areEqual('NEEDS_INPUT', res.card.status, 'Unknown priority needs input');
        Assert.isTrue(res.message.startsWith('Priority must be one or more of: '), res.message);
        Assert.isTrue(res.message.contains('High'), 'Valid values are listed');
    }

    /* ---------- Contact and Opportunity sorting ---------- */

    private static Record360CardService.Response runAccountTable(String related, String sortBy) {
        Record360CardService.Request req = new Record360CardService.Request();
        req.objectName = 'Account';
        req.searchTerm = ACCOUNT_NAME;
        req.relatedOnly = related;
        req.sortBy = sortBy;
        return Record360CardService.getCard(new List<Record360CardService.Request>{ req })[0];
    }

    private static List<String> names(Record360CardService.Record360Section section) {
        List<String> values = new List<String>();
        for (Record360CardService.Record360Row row : section.rows) {
            values.add(row.name);
        }
        return values;
    }

    // Contacts by name both ways, and newest / oldest by the Flow's created-date order.
    @IsTest
    static void contactsSortedByNameAndDate() {
        Account acct = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME];
        Contact adams = new Contact(FirstName = 'Ava', LastName = 'Adams', AccountId = acct.Id);
        Contact zim = new Contact(FirstName = 'Zed', LastName = 'Zimmer', AccountId = acct.Id);
        insert new List<Contact>{ adams, zim };
        Contact nora = [SELECT Id FROM Contact WHERE LastName = 'Quillfeather'];
        // Created order: Zimmer (oldest), Nora, Adams (newest).
        Test.setCreatedDate(zim.Id, Datetime.now().addDays(-3));
        Test.setCreatedDate(nora.Id, Datetime.now().addDays(-2));
        Test.setCreatedDate(adams.Id, Datetime.now().addDays(-1));
        Test.startTest();
        Record360CardService.Response az = runAccountTable('Contacts', 'Name A to Z');
        Record360CardService.Response za = runAccountTable('Contacts', 'name_z_to_a');
        Record360CardService.Response newest = runAccountTable('Contacts', 'Newest');
        Record360CardService.Response oldest = runAccountTable('Contacts', 'Oldest');
        Record360CardService.Response wrongKey = runAccountTable('Contacts', 'Priority High to Low');
        Test.stopTest();
        Assert.areEqual(new List<String>{ 'Ava Adams', 'Nora Quillfeather', 'Zed Zimmer' }, names(az.card.sections[0]), 'A to Z');
        Assert.areEqual('Contacts (name, A to Z)', az.card.sections[0].title, 'Title names the order');
        Assert.areEqual(new List<String>{ 'Zed Zimmer', 'Nora Quillfeather', 'Ava Adams' }, names(za.card.sections[0]), 'Z to A');
        Assert.areEqual(new List<String>{ 'Ava Adams', 'Nora Quillfeather', 'Zed Zimmer' }, names(newest.card.sections[0]), 'Newest first');
        Assert.areEqual(new List<String>{ 'Zed Zimmer', 'Nora Quillfeather', 'Ava Adams' }, names(oldest.card.sections[0]), 'Oldest first');
        Assert.areEqual('Contacts', wrongKey.card.sections[0].title, 'A Case-only order leaves Contacts as they are');
    }

    // Opportunities by amount and close date (blanks last), and a full card sorts every table it can.
    @IsTest
    static void opportunitiesSortedByAmountAndCloseDate() {
        Account acct = [SELECT Id FROM Account WHERE Name = :ACCOUNT_NAME];
        insert new List<Opportunity>{
            new Opportunity(Name = 'Zephyr Big', StageName = 'Prospecting', CloseDate = Date.today().addDays(90), Amount = 9000, AccountId = acct.Id),
            new Opportunity(Name = 'Zephyr Small', StageName = 'Prospecting', CloseDate = Date.today().addDays(10), Amount = 1000, AccountId = acct.Id),
            new Opportunity(Name = 'Zephyr Unpriced', StageName = 'Prospecting', CloseDate = Date.today().addDays(60), AccountId = acct.Id)
        };
        Test.startTest();
        Record360CardService.Response high = runAccountTable('Opportunities', 'Amount High to Low');
        Record360CardService.Response low = runAccountTable('Opportunities', 'amount low to high');
        Record360CardService.Response soon = runAccountTable('Opportunities', 'Close Date Soonest');
        Record360CardService.Response late = runAccountTable('Opportunities', 'Close Date Latest');
        Record360CardService.Response full = runAccountTable(null, 'Newest');
        Test.stopTest();
        Assert.areEqual(new List<String>{ 'Zephyr Big', 'Zephyr Expansion', 'Zephyr Small', 'Zephyr Unpriced' }, names(high.card.sections[0]), 'Amount high to low, blank last');
        Assert.areEqual(new List<String>{ 'Zephyr Small', 'Zephyr Expansion', 'Zephyr Big', 'Zephyr Unpriced' }, names(low.card.sections[0]), 'Amount low to high, blank last');
        Assert.areEqual(new List<String>{ 'Zephyr Small', 'Zephyr Expansion', 'Zephyr Unpriced', 'Zephyr Big' }, names(soon.card.sections[0]), 'Close date soonest');
        Assert.areEqual(new List<String>{ 'Zephyr Big', 'Zephyr Unpriced', 'Zephyr Expansion', 'Zephyr Small' }, names(late.card.sections[0]), 'Close date latest');
        Assert.areEqual('Opportunities (amount, high to low)', high.card.sections[0].title, 'Title names the order');
        Assert.areEqual(3, full.card.sections.size(), 'Full card keeps all three tables');
        for (Record360CardService.Record360Section sec : full.card.sections) {
            Assert.isTrue(sec.title.endsWith('(newest first)'), 'Every table sorted: ' + sec.title);
        }
    }
}

/*
 * record360CardRenderer
 * Draws the Information Agent result card (Custom Lightning Type c__record360Card).
 * The value comes from Record360CardService: status, message, mainRecord, details and sections.
 * Every record name is a link; clicking it navigates to the record page with NavigationMixin,
 * so no instance URL is hardcoded and the link stays inside Lightning Experience.
 */
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { getRecords } from 'lightning/uiRecordApi';

// Account Website read straight from the record (Lightning Data Service applies sharing and FLS).
// The Agentforce panel replaces web addresses in the agent's output with "URL_Redacted",
// so the card does not rely on the agent's copy of this value.
const ACCOUNT_WEBSITE_FIELD = 'Account.Website';

// Placeholder the Agentforce panel puts in place of a blocked web address.
const REDACTED_PLACEHOLDER = 'URL_Redacted';

// Icon per object for the card and section headings.
const ICONS = {
    Account: 'standard:account',
    Contact: 'standard:contact',
    Opportunity: 'standard:opportunity',
    Case: 'standard:case'
};

// Plural object labels for the matches heading.
// Rows shown per related section before "Show more" is clicked.
const ROWS_BEFORE_SHOW_MORE = 4;

// Detail labels whose value is a web address, drawn as a link that opens the site.
const WEBSITE_LABELS = new Set(['Website']);

/*
 * Returns a safe http(s) address for a website value, or null when it is not one.
 * Values without a scheme (e.g. "www.example.com") get https://. Any other scheme
 * (javascript:, data:, mailto: ...) is refused, so only web pages can be opened.
 */
function toWebsiteHref(value) {
    const text = (value ?? '').trim();
    if (!text || text === '-' || text === REDACTED_PLACEHOLDER || /\s/.test(text)) {
        return null;
    }
    const withScheme = /^[a-z][a-z0-9+.-]*:/i.test(text) ? text : `https://${text}`;
    try {
        const parsed = new URL(withScheme);
        return parsed.protocol === 'http:' || parsed.protocol === 'https:' ? parsed.href : null;
    } catch (e) {
        return null;
    }
}

// Adds a key, and for website fields a link address, to each detail.
// websiteFromRecord, when given, replaces the agent's Website value (read from the record itself).
function toDetailItems(details, keyPrefix, websiteFromRecord) {
    return (details ?? []).map((detail, index) => {
        const isWebsite = WEBSITE_LABELS.has(detail.label);
        const value = isWebsite && websiteFromRecord !== undefined ? websiteFromRecord : detail.value;
        const href = isWebsite ? toWebsiteHref(value) : null;
        return {
            ...detail,
            value,
            key: `${keyPrefix}-${index}`,
            isLink: !!href,
            href,
            linkAriaLabel: href ? `Open ${value} in a new tab` : null
        };
    });
}

const PLURALS = {
    Account: 'Accounts',
    Contact: 'Contacts',
    Opportunity: 'Opportunities',
    Case: 'Cases'
};

export default class Record360CardRenderer extends NavigationMixin(LightningElement) {
    @api value;

    // Section keys the user has expanded with "Show more". Replaced (not mutated) so the card re-renders.
    expandedSections = {};

    // Account Id -> Website ('-' when blank), read from the records with Lightning Data Service.
    websitesById = {};

    // Account Ids on this card (main record and matches); undefined when the card has no Accounts.
    get websiteRecordsConfig() {
        if (this.value?.objectName !== 'Account') {
            return undefined;
        }
        const ids = [this.value?.mainRecord?.recordId]
            .concat((this.value?.matches ?? []).map((match) => match.record?.recordId))
            .filter((id) => !!id);
        if (ids.length === 0) {
            return undefined;
        }
        return [{ recordIds: [...new Set(ids)], optionalFields: [ACCOUNT_WEBSITE_FIELD] }];
    }

    // Reads each Account's Website; a record the user cannot see, or a hidden field, is left out.
    @wire(getRecords, { records: '$websiteRecordsConfig' })
    wiredWebsites({ data, error }) {
        try {
            if (data) {
                const websites = {};
                (data.results ?? []).forEach((result) => {
                    const record = result.result;
                    const field = record?.fields?.Website;
                    if (result.statusCode === 200 && record?.id && field !== undefined) {
                        websites[record.id] = field.value ? field.value : '-';
                    }
                });
                this.websitesById = websites;
            } else if (error) {
                // Keep the agent's value; the card still draws.
                console.log(JSON.stringify(error), true);
            }
        } catch (e) {
            console.log(e.stack, true);
        }
    }

    // Website read from the record for one Account Id, or undefined when it was not read.
    websiteFor(recordId) {
        return recordId ? this.websitesById[recordId] : undefined;
    }

    // True when there is a main record to draw (status OK).
    get hasMainRecord() {
        return this.value?.status === 'OK' && !!this.value?.mainRecord;
    }

    // True when the card only carries a message (no records to draw).
    get isMessageOnly() {
        return !this.hasMainRecord && this.sections.length === 0 && !this.hasMatches;
    }

    // True when several records matched; each is drawn with its own details.
    get hasMatches() {
        return this.matches.length > 0;
    }

    // Heading above the matches, e.g. "Matching Accounts (2)".
    get matchesHeading() {
        const plural = PLURALS[this.value?.objectName] ?? 'Records';
        return `Matching ${plural} (${this.matches.length})`;
    }

    // Matching records with keyed details, ready for the template.
    get matches() {
        return (this.value?.matches ?? []).map((match, matchIndex) => ({
            key: match.record?.recordId ?? `match-${matchIndex}`,
            recordId: match.record?.recordId,
            name: match.record?.name,
            url: match.record?.url,
            details: toDetailItems(
                match.details,
                `match-${matchIndex}-detail`,
                this.websiteFor(match.record?.recordId)
            )
        }));
    }

    get message() {
        return this.value?.message ?? '';
    }

    get mainRecord() {
        return this.value?.mainRecord ?? {};
    }

    get mainIcon() {
        return ICONS[this.value?.objectName] ?? 'standard:record';
    }

    get objectLabel() {
        return this.value?.objectName ?? '';
    }

    get details() {
        return toDetailItems(this.value?.details, 'detail', this.websiteFor(this.value?.mainRecord?.recordId));
    }

    // Sections with keyed rows and cells ready for the template.
    get sections() {
        return (this.value?.sections ?? []).map((section, sectionIndex) => {
            const columns = section.columns ?? [];
            return {
                key: `section-${sectionIndex}`,
                title: section.title,
                heading: `${section.title} (${section.recordCount ?? 0})`,
                icon: ICONS[section.objectName] ?? 'standard:record',
                nameColumn: columns[0] ?? 'Name',
                valueColumns: columns.slice(1).map((label, index) => ({ label, key: `col-${index}` })),
                isEmpty: (section.rows ?? []).length === 0,
                allRows: (section.rows ?? []).map((row, rowIndex) => ({
                    key: row.recordId ?? `row-${rowIndex}`,
                    recordId: row.recordId,
                    name: row.name,
                    url: row.url,
                    cells: (row.values ?? []).map((cell, cellIndex) => ({
                        key: `cell-${cellIndex}`,
                        value: cell,
                        label: columns[cellIndex + 1] ?? ''
                    }))
                }))
            };
        }).map((section) => {
            // Show the first rows only; the rest appear when the user clicks "Show more".
            const isExpanded = !!this.expandedSections[section.key];
            const hiddenCount = section.allRows.length - ROWS_BEFORE_SHOW_MORE;
            return {
                ...section,
                rows: isExpanded ? section.allRows : section.allRows.slice(0, ROWS_BEFORE_SHOW_MORE),
                hasMoreRows: hiddenCount > 0,
                isExpanded,
                toggleLabel: isExpanded ? 'Show less' : `Show more (${section.allRows.length})`,
                toggleAriaLabel: isExpanded
                    ? `Show fewer ${section.title}`
                    : `Show all ${section.allRows.length} ${section.title}`
            };
        });
    }

    // Expands or collapses one section's rows.
    handleToggleRows(event) {
        const sectionKey = event.currentTarget.dataset.sectionKey;
        if (!sectionKey) {
            return;
        }
        this.expandedSections = { ...this.expandedSections, [sectionKey]: !this.expandedSections[sectionKey] };
    }

    // Opens the clicked record in Lightning Experience.
    handleOpenRecord(event) {
        try {
            event.preventDefault();
            const recordId = event.currentTarget.dataset.recordId;
            if (!recordId) {
                return;
            }
            this[NavigationMixin.Navigate]({
                type: 'standard__recordPage',
                attributes: { recordId, actionName: 'view' }
            });
        } catch (e) {
            // Fall back to the plain link if navigation is not available in this surface.
            console.log(e.stack, true);
            window.location.assign(event.currentTarget.getAttribute('href'));
        }
    }
}
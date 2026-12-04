namespace ControlManagement.Api.Services;

// -----------------------------------------------------------------------------
// Declarative sheet schema for the bulk upload workbook.
// One entry per business table: sheet name, friendly label, and column
// definitions (header text, required flag, data type hint, help text).  The
// same declarations drive both template generation and upload validation so
// the two paths cannot drift out of sync.
//
// Revised 2026-11 to the current repository model:
//   * SourceClassification sheet (statement_classification) -- new; source
//     statements can now cite classifications created in the same file (079).
//   * Practice code is optional -- blank gets the next PR-### (050).
//   * Obligations are typed (026/086): one sheet per type -- State,
//     Execution, Assurance (scheduled only), Event Response (People / Asset
//     event + due-within days), Constraint.  The untyped 'Obligation' sheet
//     is gone.
//   * Evidence carries evidenceCadence (077).
//   * Obligation <-> Source Statement mapping sheet (056) -- new.
//   * Practice <-> Obligation mapping is statement-scoped (074/088): the
//     release is the statement's own, and the Practice must already be
//     mapped to that statement.
//   * Every mapping sheet accepts an optional structureNodeReference to pick
//     the right statement when a reference repeats under different nodes (061).
//   * Practices are referenced by Practice Code OR exact Practice Name.
// -----------------------------------------------------------------------------

public enum BulkColumnType { Text, Integer, Decimal, Date, Boolean }

public sealed record BulkColumn(
    string Header,
    string PropertyName,
    bool Required,
    BulkColumnType Type = BulkColumnType.Text,
    int MaxLength = 0,
    string Help = "",
    string[]? AllowedValues = null,
    // Name of a list on the ReferenceValues sheet the template uses as an
    // in-cell dropdown for this column.  Purely a typing aid -- validation
    // never depends on it.
    string? ListName = null);

public sealed record BulkSheet(
    string SheetName,
    string TableLabel,
    string EntityKey,
    string Instructions,
    BulkColumn[] Columns,
    // Obligation type_code (obligation_type_master) for the typed obligation
    // sheets; null for every other sheet.
    string? ObligationTypeCode = null);

public static class BulkUploadSchema
{
    // Shared by every typed obligation sheet -- these are the Obligation
    // Master fields the Obligation Master screen collects for every type.
    private static BulkColumn[] ObligationCommon(params BulkColumn[] typed) =>
    [
        new("obligationName",        "obligationName",        true,  BulkColumnType.Text, 500,  "Unique across all obligation sheets and the database. Mapping and evidence sheets refer to the obligation by this name."),
        new("obligationDescription", "obligationDescription", false, BulkColumnType.Text, 4000, "Obligation Description shown on the Obligation Master screen."),
        new("keywords",              "keywords",              false, BulkColumnType.Text, 4000, "Comma-separated."),
        new("retentionRequirement",  "retentionRequirement",  false, BulkColumnType.Text, 250),
        new("remarks",               "remarks",               false, BulkColumnType.Text, 4000, "Back-end note; not shown on the screen."),
        .. typed
    ];

    // Sheet order matters at commit time -- parent rows must be inserted before
    // their children so foreign-key lookups can find them.
    public static readonly BulkSheet[] Sheets =
    [
        new BulkSheet("Authority", "Authority", "authorities",
            "One row per issuing/regulatory body. authorityCode must be unique.",
            new BulkColumn[]
            {
                new("authorityCode",   "authorityCode",   true,  BulkColumnType.Text, 80,  "Unique short code, e.g. 'RBI'."),
                new("authorityName",   "authorityName",   true,  BulkColumnType.Text, 250, "Full display name."),
                new("description",     "description",     false, BulkColumnType.Text, 4000),
                new("jurisdiction",    "jurisdiction",    false, BulkColumnType.Text, 160),
                new("website",         "website",         false, BulkColumnType.Text, 500)
            }),

        new BulkSheet("Artifact", "Artifact", "artifacts",
            "One row per regulation/standard/directive. authorityCode must exist in the Authority sheet or the database.",
            new BulkColumn[]
            {
                new("authorityCode",   "authorityCode",   true,  BulkColumnType.Text, 80,  "Must match an Authority row in this file or an active authority in the database."),
                new("artifactCode",    "artifactCode",    true,  BulkColumnType.Text, 100, "Unique across all artifacts."),
                new("artifactName",    "artifactName",    true,  BulkColumnType.Text, 300),
                new("description",     "description",     false, BulkColumnType.Text, 4000),
                new("artifactCategory","artifactCategory",true,  BulkColumnType.Text, 80),
                new("industry",        "industry",        false, BulkColumnType.Text, 160),
                new("jurisdiction",    "jurisdiction",    false, BulkColumnType.Text, 160)
            }),

        new BulkSheet("Release", "Release", "releases",
            "Versioned publications under an Artifact. (artifactCode, versionNo) must be unique.",
            new BulkColumn[]
            {
                new("artifactCode",  "artifactCode",  true,  BulkColumnType.Text, 100, "Existing or newly-added Artifact code."),
                new("versionNo",     "versionNo",     true,  BulkColumnType.Text, 80),
                new("effectiveDate", "effectiveDate", false, BulkColumnType.Date,  0,   "YYYY-MM-DD."),
                new("endDate",       "endDate",       false, BulkColumnType.Date,  0,   "YYYY-MM-DD (leave blank if open)."),
                new("releaseNotes",  "releaseNotes",  false, BulkColumnType.Text, 4000),
                new("releaseStatus", "releaseStatus", false, BulkColumnType.Text, 30,  "Draft (default) or Active. Organisations can subscribe only to an Active release.", new[] { "Draft", "Active" }, "ReleaseStatus")
            }),

        new BulkSheet("SourceClassification", "Source Classification", "statement-classifications",
            "Classifications (categories) of a release. classificationCode is unique within the release. Source statements list these codes in their classificationCode column.",
            new BulkColumn[]
            {
                new("artifactCode",         "artifactCode",         true,  BulkColumnType.Text,    100),
                new("versionNo",            "versionNo",            true,  BulkColumnType.Text,    80,  "Combined with artifactCode identifies the release (Release sheet or database)."),
                new("classificationCode",   "classificationCode",   true,  BulkColumnType.Text,    80,  "Unique within the release. Must not contain | ; or , (those separate codes on the SourceStatement sheet)."),
                new("classificationName",   "classificationName",   true,  BulkColumnType.Text,    200),
                new("classificationScheme", "classificationScheme", false, BulkColumnType.Text,    200, "e.g. 'Control Type', 'Security Property'."),
                new("description",          "description",          false, BulkColumnType.Text,    4000),
                new("displayOrder",         "displayOrder",         false, BulkColumnType.Integer, 0)
            }),

        new BulkSheet("SourceStructure", "Source Structure", "source-structure",
            "Native hierarchy of the release. parentNodeReference (if provided) must match nodeReference of another row in the same release.",
            new BulkColumn[]
            {
                new("artifactCode",        "artifactCode",        true,  BulkColumnType.Text,    100),
                new("versionNo",           "versionNo",           true,  BulkColumnType.Text,    80,  "Combined with artifactCode identifies the release."),
                new("parentNodeReference", "parentNodeReference", false, BulkColumnType.Text,    160, "Blank for root nodes; otherwise must match another nodeReference in the same release."),
                new("nodeLevel",           "nodeLevel",           true,  BulkColumnType.Integer, 0,   "1 for top-level; increase by 1 per depth."),
                new("nodeType",            "nodeType",            true,  BulkColumnType.Text,    100, "e.g. Chapter, Section, Clause."),
                new("nodeReference",       "nodeReference",       true,  BulkColumnType.Text,    160, "Unique within a release."),
                new("nodeTitle",           "nodeTitle",           false, BulkColumnType.Text,    500),
                new("description",         "description",         false, BulkColumnType.Text,    4000),
                new("displayOrder",        "displayOrder",        false, BulkColumnType.Integer, 0)
            }),

        new BulkSheet("SourceStatement", "Source Statement", "framework-statements",
            "Statements under source structure nodes. statementReference is unique under its structureNodeReference (two nodes in one release may each carry the same reference).",
            new BulkColumn[]
            {
                new("artifactCode",           "artifactCode",           true,  BulkColumnType.Text,    100),
                new("versionNo",              "versionNo",              true,  BulkColumnType.Text,    80),
                new("structureNodeReference", "structureNodeReference", true,  BulkColumnType.Text,    160, "Must match a nodeReference in the same release (SourceStructure sheet or database)."),
                new("classificationCode",     "classificationCode",     false, BulkColumnType.Text,    400, "Optional. One or more classification codes separated by | ; or , -- each must exist in this release (SourceClassification sheet or database)."),
                new("statementReference",     "statementReference",     true,  BulkColumnType.Text,    160),
                new("statementTitle",         "statementTitle",         false, BulkColumnType.Text,    500),
                new("statementText",          "statementText",          true,  BulkColumnType.Text,    4000),
                new("statementType",          "statementType",          false, BulkColumnType.Text,    100),
                new("remarks",                "remarks",                false, BulkColumnType.Text,    4000),
                new("displayOrder",           "displayOrder",           false, BulkColumnType.Integer, 0)
            }),

        new BulkSheet("Practice", "Practice", "requirements",
            "Global Practices master. Leave requirementCode blank to get the next PR-### code. Other sheets refer to a Practice by its code or its exact name.",
            new BulkColumn[]
            {
                new("requirementCode",     "requirementCode",     false, BulkColumnType.Text, 100, "Optional. Blank = system generates the next PR-### code. If given, must be unique."),
                new("requirementName",     "requirementName",     true,  BulkColumnType.Text, 300, "Practice Name. Keep it unique if other sheets refer to this Practice by name."),
                new("requirementStatement","requirementStatement",true,  BulkColumnType.Text, 4000, "Practice description."),
                new("objective",           "objective",           false, BulkColumnType.Text, 4000),
                new("keywords",            "keywords",            false, BulkColumnType.Text, 4000, "Comma-separated.")
            }),

        new BulkSheet("PracticeSourceStatementMapping", "Practice - Source Statement Mapping", "source-control-mappings",
            "Many-to-many: one row per (Practice, Source Statement) pair. A pair that already exists is skipped.",
            new BulkColumn[]
            {
                new("practice",               "practice",               true,  BulkColumnType.Text, 300, "Practice Code (e.g. PR-012) or exact Practice Name, from the Practice sheet or the database."),
                new("artifactCode",           "artifactCode",           true,  BulkColumnType.Text, 100),
                new("versionNo",              "versionNo",              true,  BulkColumnType.Text, 80),
                new("structureNodeReference", "structureNodeReference", false, BulkColumnType.Text, 160, "Optional. Needed only when the same statementReference exists under more than one node in the release."),
                new("statementReference",     "statementReference",     true,  BulkColumnType.Text, 160)
            }),

        new BulkSheet("ObligationState", "Obligation - State", "obligations",
            "State obligations: what must be / continue to be true. One row per obligation.",
            ObligationCommon(
                new("attribute", "attribute", true,  BulkColumnType.Text, 250, "What is measured, e.g. 'Password minimum length'."),
                new("operator",  "operator",  true,  BulkColumnType.Text, 30,  "e.g. >=, =, <=, in, contains, exists."),
                new("value",     "value",     true,  BulkColumnType.Text, 500, "e.g. 12, true, AES-256."),
                new("unit",      "unit",      false, BulkColumnType.Text, 50,  "e.g. characters, days."),
                new("tolerance", "tolerance", false, BulkColumnType.Text, 200)),
            "State"),

        new BulkSheet("ObligationExecution", "Obligation - Execution", "obligations",
            "Execution obligations: what must be done and when. One row per obligation.",
            ObligationCommon(
                new("action",             "action",             true,  BulkColumnType.Text, 1000, "The activity that must be performed."),
                new("executionFrequency", "executionFrequency", false, BulkColumnType.Text, 100,  "A frequency from the ReferenceValues sheet (value or label).", null, "Frequency"),
                new("triggerCondition",   "triggerCondition",   false, BulkColumnType.Text, 500),
                new("responsibleParty",   "responsibleParty",   false, BulkColumnType.Text, 250),
                new("dueWithin",          "dueWithin",          false, BulkColumnType.Text, 500,  "e.g. 'Within 5 working days of the quarter end'.")),
            "Execution"),

        new BulkSheet("ObligationAssurance", "Obligation - Assurance", "obligations",
            "Assurance obligations: what must be verified, on a schedule. (Event-driven obligations go on the ObligationEventResponse sheet.)",
            ObligationCommon(
                new("verificationMethod", "verificationMethod", true,  BulkColumnType.Text, 500, "How fulfilment is verified, e.g. 'Quarterly access review'."),
                new("scope",              "scope",              false, BulkColumnType.Text, 500),
                new("assuranceFrequency", "assuranceFrequency", true,  BulkColumnType.Text, 100, "A frequency from the ReferenceValues sheet (value or label). Required, as on the Obligation Master screen.", null, "Frequency"),
                new("assuranceParty",     "assuranceParty",     false, BulkColumnType.Text, 250)),
            "Assurance"),

        new BulkSheet("ObligationEventResponse", "Obligation - Event Response", "obligations",
            "Event Response obligations: when a People / Asset event occurs, what must happen and within how many days.",
            ObligationCommon(
                new("eventDomain",    "eventDomain",    true,  BulkColumnType.Text,    120,  "People or Asset (see ReferenceValues).", null, "EventDomain"),
                new("event",          "event",          true,  BulkColumnType.Text,    120,  "An active event under that domain, e.g. Onboarding, Offboarding, Commissioning, Decommissioning (name or code).", null, "Event"),
                new("responseAction", "responseAction", true,  BulkColumnType.Text,    1000, "What must be done when the event occurs."),
                new("slaDays",        "slaDays",        false, BulkColumnType.Integer, 0,    "Due within N days of the event (0 - 3650). Blank = no deadline."),
                new("escalationPath", "escalationPath", false, BulkColumnType.Text,    500)),
            "EventResponse"),

        new BulkSheet("ObligationConstraint", "Obligation - Constraint", "obligations",
            "Constraint obligations: a boundary / prohibition that must never be violated. One row per obligation.",
            ObligationCommon(
                new("prohibitedCondition", "prohibitedCondition", true,  BulkColumnType.Text, 1000, "What must never happen."),
                new("scope",               "scope",               false, BulkColumnType.Text, 500),
                new("exceptionPolicy",     "exceptionPolicy",     false, BulkColumnType.Text, 500)),
            "Constraint"),

        new BulkSheet("ObligationEvidence", "Obligation Evidence", "obligations",
            "Evidence expected for an obligation. Uniqueness: (obligationName, evidenceTypeCode, assuranceFrequency) -- the same evidence type may repeat under one obligation when the frequency differs.",
            new BulkColumn[]
            {
                new("obligationName",     "obligationName",     true,  BulkColumnType.Text, 500, "An obligation from any Obligation sheet in this file, or an existing active obligation."),
                new("evidenceTypeCode",   "evidenceTypeCode",   true,  BulkColumnType.Text, 160, "An evidence type from the ReferenceValues sheet -- its code or its name.", null, "EvidenceType"),
                new("assuranceFrequency", "assuranceFrequency", false, BulkColumnType.Text, 100, "Optional frequency from the ReferenceValues sheet (value or label).", null, "Frequency"),
                new("evidenceCadence",    "evidenceCadence",    false, BulkColumnType.Text, 30,  "Recurring (default) = a new artefact every cycle; OneTime = produced once.", null, "EvidenceCadence"),
                new("retentionRequirement","retentionRequirement",false, BulkColumnType.Text, 250),
                new("remarks",            "remarks",            false, BulkColumnType.Text, 4000, "Evidence details.")
            }),

        new BulkSheet("ObligationStatementMapping", "Obligation - Source Statement Mapping", "obligations",
            "The Source Statements an obligation is written against (Obligation Master > Source Statements). One row per (Obligation, Statement) pair. A pair that already exists is skipped.",
            new BulkColumn[]
            {
                new("obligationName",         "obligationName",         true,  BulkColumnType.Text, 500, "An obligation from this file or the database."),
                new("artifactCode",           "artifactCode",           true,  BulkColumnType.Text, 100),
                new("versionNo",              "versionNo",              true,  BulkColumnType.Text, 80),
                new("structureNodeReference", "structureNodeReference", false, BulkColumnType.Text, 160, "Optional. Needed only when the statementReference repeats under more than one node."),
                new("statementReference",     "statementReference",     true,  BulkColumnType.Text, 160)
            }),

        new BulkSheet("PracticeObligationMapping", "Practice - Obligation Mapping", "obligation-mappings",
            "Assigns an obligation to a Practice for one Source Statement (the Practices - Obligation Mapping matrix). The Practice must be mapped to that statement (PracticeSourceStatementMapping sheet or database). The obligation is declared against the statement automatically if it is not already.",
            new BulkColumn[]
            {
                new("obligationName",         "obligationName",         true,  BulkColumnType.Text, 500, "An obligation from this file or the database."),
                new("practice",               "practice",               true,  BulkColumnType.Text, 300, "Practice Code or exact Practice Name."),
                new("artifactCode",           "artifactCode",           true,  BulkColumnType.Text, 100),
                new("versionNo",              "versionNo",              true,  BulkColumnType.Text, 80),
                new("structureNodeReference", "structureNodeReference", false, BulkColumnType.Text, 160, "Optional. Needed only when the statementReference repeats under more than one node."),
                new("statementReference",     "statementReference",     true,  BulkColumnType.Text, 160)
            })
    ];

    public static BulkSheet? FindByEntity(string entityKey) =>
        Array.Find(Sheets, s => s.EntityKey.Equals(entityKey, StringComparison.OrdinalIgnoreCase));

    public static IEnumerable<BulkSheet> ObligationSheets => Sheets.Where(s => s.ObligationTypeCode is not null);
}

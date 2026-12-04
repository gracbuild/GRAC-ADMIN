using System.Data;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using ClosedXML.Excel;
using ControlManagement.Api.Models;
using Microsoft.Data.SqlClient;

namespace ControlManagement.Api.Services;

// -----------------------------------------------------------------------------
// Bulk upload orchestrator.
//   * BuildTemplateAsync -> multi-sheet .xlsx with instructions + headers, plus
//                           a ReferenceValues sheet read from the database
//                           (frequencies, evidence types, events ...) that
//                           drives the in-cell dropdowns.
//   * ValidateAsync      -> parse + validate against schema and existing DB.
//                           Never touches the database beyond reads.
//   * CommitAsync        -> validate again, then INSERT every row inside a
//                           single SqlTransaction.  Any failure rolls the
//                           whole workbook back so we never leave a partial
//                           upload behind.  This is the "all-or-nothing"
//                           guarantee the user asked for.
//
// The insert path deliberately bypasses dbo.cm_manage_repository so that a
// large upload does not spawn hundreds of maker-checker change requests.  It
// writes directly to the same tables with status='Active' and the current
// admin as entered_by, which matches how a fully-approved single-record add
// eventually lands in the master tables.  The typed-obligation and mapping
// writes follow the column shape the ISO 27002 loaders (081/084) and the
// current save procedures (086/088) use, so a bulk-loaded record reads
// exactly like one saved from the screens.
// -----------------------------------------------------------------------------

public interface IBulkUploadService
{
    Task<byte[]> BuildTemplateAsync(CancellationToken cancellationToken);
    Task<BulkUploadReport> ValidateAsync(Stream workbook, CancellationToken cancellationToken);
    Task<BulkUploadReport> CommitAsync(Stream workbook, string enteredBy, CancellationToken cancellationToken);
    byte[] BuildErrorReport(IEnumerable<BulkUploadIssue> issues);
}

public sealed class BulkUploadService(IConfiguration configuration, ILogger<BulkUploadService> logger) : IBulkUploadService
{
    private const string ReferenceSheetName = "ReferenceValues";

    // ----------------------- Template generation -----------------------------
    public async Task<byte[]> BuildTemplateAsync(CancellationToken cancellationToken)
    {
        // The reference lists come from the live database so the dropdowns
        // offer exactly what validation will accept.  If the database cannot
        // be reached the template is still produced -- just without lists.
        DbLookups? lookups = null;
        try
        {
            await using var connection = OpenConnection();
            await connection.OpenAsync(cancellationToken);
            lookups = await LoadLookupsAsync(connection, null, cancellationToken);
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Bulk upload template: reference lists could not be loaded; template generated without them.");
        }
        return BuildTemplate(lookups);
    }

    private static byte[] BuildTemplate(DbLookups? lookups)
    {
        using var workbook = new XLWorkbook();

        var readme = workbook.Worksheets.Add("README");
        readme.Cell(1, 1).Value = "GRAC Control Management - Bulk Upload Template";
        readme.Cell(1, 1).Style.Font.Bold = true;
        readme.Cell(1, 1).Style.Font.FontSize = 14;
        var notes = new[]
        {
            "Fill only the sheets you want to upload. Empty sheets are ignored. Do not delete any sheet.",
            "Do not rename sheets, add/remove/reorder columns, or edit rows 1-3. Data starts at row 4.",
            "Columns marked * (blue header) are required. Hover a header for its help text.",
            "Dates must be in YYYY-MM-DD format.",
            "A row may refer to a record in the database OR to a row added in another sheet of this same file (e.g. a Release added on the Release sheet).",
            "Practices are referred to by Practice Code or exact Practice Name. Leave requirementCode blank to get the next PR-### code.",
            "Obligations: one sheet per type (State, Execution, Assurance, Event Response, Constraint). obligationName must be unique across all of them and the database; other sheets refer to an obligation by this name.",
            "Statements are found by artifactCode + versionNo + statementReference. Add structureNodeReference only when the same statementReference exists under more than one node.",
            "Mapping rows that already exist are skipped, not duplicated.",
            "Practice - Obligation Mapping needs the Practice to be mapped to that statement first (PracticeSourceStatementMapping sheet or database).",
            "Uploads are all-or-nothing: if any row fails validation, the entire workbook is rejected and nothing is inserted. Validate first, fix the errors from the error report, then commit.",
            "Records are loaded directly as Active (Releases as Draft unless releaseStatus says Active) without maker-checker approval.",
            "ReferenceValues lists the codes this database accepts (frequencies, evidence types, events). Do not edit it; it is not uploaded."
        };
        var row = 3;
        foreach (var note in notes) readme.Cell(row++, 1).Value = "- " + note;
        row++;
        readme.Cell(row, 1).Value = "Sheets, in load order:";
        readme.Cell(row, 1).Style.Font.Bold = true;
        row++;
        foreach (var sheet in BulkUploadSchema.Sheets)
        {
            readme.Cell(row, 1).Value = sheet.SheetName;
            readme.Cell(row, 2).Value = sheet.TableLabel;
            readme.Cell(row, 3).Value = sheet.Instructions;
            row++;
        }
        readme.Column(1).Width = 34;
        readme.Column(2).Width = 36;
        readme.Column(3).Width = 120;

        foreach (var sheet in BulkUploadSchema.Sheets)
        {
            var ws = workbook.Worksheets.Add(sheet.SheetName);
            // Row 1: sheet-level instructions banner.
            ws.Cell(1, 1).Value = sheet.Instructions;
            ws.Cell(1, 1).Style.Font.Italic = true;
            ws.Cell(1, 1).Style.Alignment.WrapText = true;
            ws.Range(1, 1, 1, Math.Max(1, sheet.Columns.Length)).Merge();
            ws.Row(1).Style.Fill.BackgroundColor = XLColor.LightYellow;

            // Row 2: column headers.
            for (var c = 0; c < sheet.Columns.Length; c++)
            {
                var col = sheet.Columns[c];
                var cell = ws.Cell(2, c + 1);
                cell.Value = col.Header + (col.Required ? " *" : "");
                cell.Style.Font.Bold = true;
                cell.Style.Fill.BackgroundColor = col.Required ? XLColor.LightBlue : XLColor.LightGray;
                if (!string.IsNullOrWhiteSpace(col.Help)) cell.GetComment().AddText(col.Help);
            }

            // Row 3: helper hint per column so first-time users know the type.
            for (var c = 0; c < sheet.Columns.Length; c++)
            {
                var col = sheet.Columns[c];
                var hint = col.Type switch
                {
                    BulkColumnType.Integer => "(integer)",
                    BulkColumnType.Decimal => "(number)",
                    BulkColumnType.Date    => "(YYYY-MM-DD)",
                    BulkColumnType.Boolean => "(true/false)",
                    _                       => col.ListName is not null ? "(pick from list)"
                                             : col.MaxLength > 0 ? $"(text, max {col.MaxLength})" : "(text)"
                };
                ws.Cell(3, c + 1).Value = hint;
                ws.Cell(3, c + 1).Style.Font.Italic = true;
                ws.Cell(3, c + 1).Style.Font.FontColor = XLColor.Gray;
            }

            ws.Row(1).Height = 45;
            ws.SheetView.FreezeRows(3);
            ws.Columns(1, sheet.Columns.Length).Width = 26;
            // Dates typed as text would otherwise be reformatted by Excel.
            for (var c = 0; c < sheet.Columns.Length; c++)
                if (sheet.Columns[c].Type == BulkColumnType.Date)
                    ws.Range(4, c + 1, 5000, c + 1).Style.NumberFormat.Format = "yyyy-mm-dd";
        }

        // ReferenceValues: one column per list.  Built after the data sheets
        // so it sits last; the dropdowns point at its ranges.
        var lists = BuildReferenceLists(lookups);
        var refWs = workbook.Worksheets.Add(ReferenceSheetName);
        refWs.Cell(1, 1).Value = "Reference values accepted by this database. Read only - not uploaded.";
        refWs.Cell(1, 1).Style.Font.Italic = true;
        var listRanges = new Dictionary<string, IXLRange>(StringComparer.OrdinalIgnoreCase);
        var refCol = 1;
        foreach (var (listName, title, values) in lists)
        {
            refWs.Cell(2, refCol).Value = title;
            refWs.Cell(2, refCol).Style.Font.Bold = true;
            refWs.Cell(2, refCol).Style.Fill.BackgroundColor = XLColor.LightGray;
            for (var i = 0; i < values.Count; i++)
            {
                refWs.Cell(3 + i, refCol).Value = values[i].Value;
                if (!string.IsNullOrEmpty(values[i].Note)) refWs.Cell(3 + i, refCol + 1).Value = values[i].Note;
            }
            if (values.Count > 0) listRanges[listName] = refWs.Range(3, refCol, 2 + values.Count, refCol);
            refWs.Column(refCol).Width = 30;
            refWs.Column(refCol + 1).Width = 30;
            refCol += 3;
        }
        if (lookups is null)
            refWs.Cell(1, 1).Value = "Frequencies, evidence types and events are filled in here from the database when the template is downloaded from the Bulk Upload screen. This copy does not have them - download it from the screen to get the dropdowns.";

        foreach (var sheet in BulkUploadSchema.Sheets)
        {
            var ws = workbook.Worksheet(sheet.SheetName);
            for (var c = 0; c < sheet.Columns.Length; c++)
            {
                var listName = sheet.Columns[c].ListName;
                if (listName is null || !listRanges.TryGetValue(listName, out var source)) continue;
                var validation = ws.Range(4, c + 1, 5000, c + 1).CreateDataValidation();
                validation.List(source, true);
                // A dropdown is a convenience; let people paste the label form
                // of a frequency too.  The server validates either way.
                validation.ErrorStyle = XLErrorStyle.Warning;
                validation.ShowErrorMessage = true;
            }
        }

        using var ms = new MemoryStream();
        workbook.SaveAs(ms);
        return ms.ToArray();
    }

    private sealed record RefValue(string Value, string? Note);

    private static List<(string ListName, string Title, List<RefValue> Values)> BuildReferenceLists(DbLookups? lk)
    {
        var lists = new List<(string, string, List<RefValue>)>
        {
            ("ReleaseStatus", "releaseStatus", new() { new("Draft", null), new("Active", null) }),
            ("EvidenceCadence", "evidenceCadence",
                (lk is { EvidenceCadences.Count: > 0 } ? lk.EvidenceCadences.OrderBy(v => v).ToList() : new List<string> { "Recurring", "OneTime" })
                .Select(v => new RefValue(v, null)).ToList())
        };
        if (lk is null) return lists;
        lists.Add(("Frequency", "frequency (value / label)",
            lk.FrequencyOptions.Select(f => new RefValue(f.Value, f.Label)).ToList()));
        lists.Add(("EvidenceType", "evidence type name / code",
            lk.EvidenceTypeOptions.Select(e => new RefValue(e.Name, e.Code)).ToList()));
        lists.Add(("EventDomain", "eventDomain",
            lk.EventOptions.Select(e => e.Domain).Distinct(StringComparer.OrdinalIgnoreCase).Select(d => new RefValue(d, null)).ToList()));
        lists.Add(("Event", "event / its domain",
            lk.EventOptions.Select(e => new RefValue(e.Event, e.Domain)).ToList()));
        return lists;
    }

    // ----------------------- Error report workbook ---------------------------
    public byte[] BuildErrorReport(IEnumerable<BulkUploadIssue> issues)
    {
        using var workbook = new XLWorkbook();
        var ws = workbook.Worksheets.Add("Errors");
        ws.Cell(1, 1).Value = "Sheet";
        ws.Cell(1, 2).Value = "Row";
        ws.Cell(1, 3).Value = "Column";
        ws.Cell(1, 4).Value = "Message";
        ws.Range(1, 1, 1, 4).Style.Font.Bold = true;
        ws.Range(1, 1, 1, 4).Style.Fill.BackgroundColor = XLColor.LightSalmon;
        var r = 2;
        foreach (var issue in issues)
        {
            ws.Cell(r, 1).Value = issue.Sheet;
            ws.Cell(r, 2).Value = issue.Row;
            ws.Cell(r, 3).Value = issue.Column;
            ws.Cell(r, 4).Value = issue.Message;
            r++;
        }
        ws.Columns().AdjustToContents();
        using var ms = new MemoryStream();
        workbook.SaveAs(ms);
        return ms.ToArray();
    }

    // ----------------------- Validate only -----------------------------------
    public async Task<BulkUploadReport> ValidateAsync(Stream workbook, CancellationToken cancellationToken)
    {
        var (parsed, report) = ParseWorkbook(workbook);
        if (report.Issues.Count > 0)
        {
            report.Success = false;
            report.Message = "The uploaded workbook has structural issues — see the error report.";
            return report;
        }

        await using var connection = OpenConnection();
        await connection.OpenAsync(cancellationToken);
        var lookups = await LoadLookupsAsync(connection, null, cancellationToken);
        ValidateAllSheets(parsed, lookups, report);

        report.Success = report.Issues.Count == 0;
        report.Message = report.Success
            ? "Validation passed. Ready to commit."
            : $"Validation failed with {report.Issues.Count} issue(s). No data will be inserted.";
        return report;
    }

    // ----------------------- Validate + commit -------------------------------
    public async Task<BulkUploadReport> CommitAsync(Stream workbook, string enteredBy, CancellationToken cancellationToken)
    {
        var (parsed, report) = ParseWorkbook(workbook);
        if (report.Issues.Count > 0)
        {
            report.Success = false;
            report.Message = "The uploaded workbook has structural issues — see the error report.";
            return report;
        }

        await using var connection = OpenConnection();
        await connection.OpenAsync(cancellationToken);
        var lookups = await LoadLookupsAsync(connection, null, cancellationToken);
        ValidateAllSheets(parsed, lookups, report);
        if (report.Issues.Count > 0)
        {
            report.Success = false;
            report.Message = $"Validation failed with {report.Issues.Count} issue(s). No data was inserted.";
            return report;
        }

        // All-or-nothing: single serializable-safe transaction across every
        // sheet.  Any failure -> rollback everything.
        await using var transaction = (SqlTransaction)await connection.BeginTransactionAsync(IsolationLevel.ReadCommitted, cancellationToken);
        try
        {
            var counts = await InsertAllAsync(connection, transaction, parsed, lookups, enteredBy, cancellationToken);
            await transaction.CommitAsync(cancellationToken);
            report.InsertedCounts = counts;
            report.Success = true;
            var written = counts.Where(c => !c.Key.Contains('(')).ToList();
            var skipped = counts.Where(c => c.Key.Contains("already existed")).Sum(c => c.Value);
            report.Message = $"Upload committed. Inserted {written.Sum(c => c.Value)} record(s) across {written.Count} table(s)."
                + (skipped > 0 ? $" {skipped} mapping row(s) already existed and were skipped." : "");
            return report;
        }
        catch (Exception ex)
        {
            try { await transaction.RollbackAsync(cancellationToken); } catch { /* swallowed — surfaced via original ex */ }
            logger.LogError(ex, "Bulk upload commit rolled back for user {EnteredBy}", enteredBy);
            report.Success = false;
            report.Message = $"Upload rolled back: {ex.Message}. No data was inserted.";
            report.Issues.Add(new BulkUploadIssue { Sheet = "(commit)", Row = 0, Column = "", Message = ex.Message });
            return report;
        }
    }

    // ==========================================================================
    // Parsing
    // ==========================================================================
    private static (Dictionary<string, List<Dictionary<string, string?>>> Parsed, BulkUploadReport Report) ParseWorkbook(Stream stream)
    {
        var report = new BulkUploadReport();
        var parsed = new Dictionary<string, List<Dictionary<string, string?>>>(StringComparer.OrdinalIgnoreCase);
        XLWorkbook workbook;
        try
        {
            workbook = new XLWorkbook(stream);
        }
        catch (Exception ex)
        {
            report.Issues.Add(new BulkUploadIssue { Sheet = "(workbook)", Row = 0, Column = "", Message = "Unable to open the uploaded file. Please upload the exact template. Detail: " + ex.Message });
            return (parsed, report);
        }

        using (workbook)
        {
            foreach (var sheet in BulkUploadSchema.Sheets)
            {
                if (!workbook.Worksheets.TryGetWorksheet(sheet.SheetName, out var ws))
                {
                    report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = 0, Column = "", Message = $"Sheet '{sheet.SheetName}' is missing. Use the latest template." });
                    continue;
                }
                var rows = new List<Dictionary<string, string?>>();
                var used = ws.RangeUsed();
                if (used is null) { parsed[sheet.SheetName] = rows; continue; }

                // Header row is row 2 in the template.  Row 1 is banner, row 3 is
                // helper hint.  Data starts at row 4.
                var headerRow = ws.Row(2);
                var lastHeaderCol = headerRow.LastCellUsed()?.Address.ColumnNumber ?? sheet.Columns.Length;
                var headerMap = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
                foreach (var col in sheet.Columns)
                {
                    var colIndex = -1;
                    for (var c = 1; c <= lastHeaderCol; c++)
                    {
                        var text = (headerRow.Cell(c).GetString() ?? "").Trim().TrimEnd('*').Trim();
                        if (text.Equals(col.Header, StringComparison.OrdinalIgnoreCase)) { colIndex = c; break; }
                    }
                    if (colIndex < 0)
                    {
                        report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = 2, Column = col.Header, Message = $"Column '{col.Header}' is missing from the header row." });
                    }
                    else
                    {
                        headerMap[col.PropertyName] = colIndex;
                    }
                }
                if (report.Issues.Any(i => i.Sheet == sheet.SheetName)) { parsed[sheet.SheetName] = rows; continue; }

                var lastRow = ws.LastRowUsed()?.RowNumber() ?? 0;
                for (var r = 4; r <= lastRow; r++)
                {
                    var record = new Dictionary<string, string?>(StringComparer.OrdinalIgnoreCase);
                    var hasAny = false;
                    foreach (var col in sheet.Columns)
                    {
                        var cell = ws.Cell(r, headerMap[col.PropertyName]);
                        var raw = ReadCell(cell, col.Type);
                        if (!string.IsNullOrWhiteSpace(raw)) hasAny = true;
                        record[col.PropertyName] = raw;
                    }
                    record["__row"] = r.ToString(CultureInfo.InvariantCulture);
                    if (hasAny) rows.Add(record);
                }
                parsed[sheet.SheetName] = rows;
                report.Sheets.Add(new BulkSheetSummary { SheetName = sheet.SheetName, TableLabel = sheet.TableLabel, TotalRows = rows.Count });
            }
        }
        return (parsed, report);
    }

    private static string? ReadCell(IXLCell cell, BulkColumnType type)
    {
        if (cell.IsEmpty()) return null;
        try
        {
            return type switch
            {
                BulkColumnType.Date when cell.DataType == XLDataType.DateTime => cell.GetDateTime().ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
                BulkColumnType.Integer when cell.DataType == XLDataType.Number => ((long)cell.GetDouble()).ToString(CultureInfo.InvariantCulture),
                BulkColumnType.Decimal when cell.DataType == XLDataType.Number => cell.GetDouble().ToString(CultureInfo.InvariantCulture),
                _ => cell.GetString()?.Trim()
            };
        }
        catch { return cell.GetString()?.Trim(); }
    }

    // ==========================================================================
    // Validation -- pure in-memory, using pre-loaded DB lookups.
    //
    // Every cross-sheet reference (statement, practice, obligation) is
    // resolved to a TOKEN and stored on the row:
    //     "db:<id>"   an existing active record
    //     "new:<key>" a row added elsewhere in this workbook
    // Duplicate checks compare tokens, so "PR-012" and "Access Control
    // Policy" naming the same Practice are recognised as the same thing, and
    // the insert phase turns tokens into ids without resolving anything a
    // second time.
    // ==========================================================================
    private const string TokStatement = "__stmt";
    private const string TokPractice = "__practice";
    private const string TokObligation = "__obl";

    private void ValidateAllSheets(Dictionary<string, List<Dictionary<string, string?>>> parsed, DbLookups lookups, BulkUploadReport report)
    {
        List<Dictionary<string, string?>> Rows(string sheet) => parsed.GetValueOrDefault(sheet) ?? new();

        // Prime new-record maps from the workbook itself so a row referring to
        // another new row in the same file resolves correctly.
        foreach (var row in Rows("Authority")) lookups.NewAuthorityCodes.Add((row["authorityCode"] ?? "").Trim());
        foreach (var row in Rows("Artifact")) lookups.NewArtifactCodes.Add((row["artifactCode"] ?? "").Trim());
        foreach (var row in Rows("Release")) lookups.NewReleaseKeys.Add(BuildReleaseKey(row["artifactCode"], row["versionNo"]));
        foreach (var row in Rows("SourceClassification"))
            lookups.NewClassificationKeys.Add(BuildReleaseKey(row["artifactCode"], row["versionNo"]) + "||" + (row["classificationCode"] ?? "").Trim().ToLowerInvariant());
        foreach (var row in Rows("SourceStructure"))
            lookups.NewNodeKeys.Add(BuildNodeKey(row["artifactCode"], row["versionNo"], row["nodeReference"]));
        foreach (var row in Rows("SourceStatement"))
        {
            // Release-level key is counted so a reference without a node can
            // be rejected as ambiguous rather than guessed; the node-level key
            // is the real identity (061).
            var relKey = BuildStatementKey(row["artifactCode"], row["versionNo"], row["statementReference"]);
            var nodeKey = BuildStatementNodeKey(row["artifactCode"], row["versionNo"], row["structureNodeReference"], row["statementReference"]);
            lookups.NewStatementKeyCounts[relKey] = lookups.NewStatementKeyCounts.GetValueOrDefault(relKey, 0) + 1;
            lookups.NewStatementNodeKeys.Add(nodeKey);
            lookups.NewStatementNodeKeyByRelKey[relKey] = nodeKey;
        }
        foreach (var row in Rows("Practice"))
        {
            var token = "new:p" + row["__row"];
            var code = (row["requirementCode"] ?? "").Trim();
            var name = (row["requirementName"] ?? "").Trim();
            if (code.Length > 0) lookups.NewPracticeTokenByCode.TryAdd(code, token);
            if (name.Length > 0)
            {
                if (!lookups.NewPracticeTokensByName.TryGetValue(name, out var list))
                    lookups.NewPracticeTokensByName[name] = list = new List<string>();
                list.Add(token);
            }
        }
        foreach (var sheet in BulkUploadSchema.ObligationSheets)
            foreach (var row in Rows(sheet.SheetName))
            {
                var name = (row["obligationName"] ?? "").Trim();
                if (name.Length > 0)
                    lookups.NewObligationNameCounts[name] = lookups.NewObligationNameCounts.GetValueOrDefault(name, 0) + 1;
            }

        foreach (var sheet in BulkUploadSchema.Sheets)
        {
            if (!parsed.TryGetValue(sheet.SheetName, out var rows) || rows.Count == 0)
            {
                var s = report.Sheets.FirstOrDefault(x => x.SheetName == sheet.SheetName);
                if (s is not null) { s.ValidRows = 0; s.InvalidRows = 0; }
                continue;
            }
            // Track sheet-level duplicates within the same file.
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var valid = 0;
            var invalid = 0;

            foreach (var row in rows)
            {
                var rowNumber = int.Parse(row["__row"]!, CultureInfo.InvariantCulture);
                var before = report.Issues.Count;

                // Column-level checks (required, length, type).
                foreach (var col in sheet.Columns)
                {
                    var value = row[col.PropertyName];
                    if (col.Required && string.IsNullOrWhiteSpace(value))
                    {
                        report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = rowNumber, Column = col.Header, Message = "Required value is missing." });
                        continue;
                    }
                    if (string.IsNullOrWhiteSpace(value)) continue;
                    if (col.MaxLength > 0 && value!.Length > col.MaxLength)
                        report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = rowNumber, Column = col.Header, Message = $"Value exceeds maximum length of {col.MaxLength} characters." });
                    if (col.Type == BulkColumnType.Integer && !long.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out _))
                        report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = rowNumber, Column = col.Header, Message = "Expected a whole number." });
                    if (col.Type == BulkColumnType.Decimal && !double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out _))
                        report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = rowNumber, Column = col.Header, Message = "Expected a number." });
                    if (col.Type == BulkColumnType.Date && !DateTime.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.None, out _))
                        report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = rowNumber, Column = col.Header, Message = "Expected a date in YYYY-MM-DD format." });
                    if (col.AllowedValues is { Length: > 0 } && !col.AllowedValues.Contains(value!.Trim(), StringComparer.OrdinalIgnoreCase))
                        report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = rowNumber, Column = col.Header, Message = $"Must be one of: {string.Join(", ", col.AllowedValues)}." });
                }

                // Sheet-specific referential / uniqueness checks.
                ValidateReferences(sheet, row, rowNumber, lookups, seen, report);

                if (report.Issues.Count == before) valid++; else invalid++;
            }

            var summary = report.Sheets.FirstOrDefault(x => x.SheetName == sheet.SheetName);
            if (summary is not null) { summary.ValidRows = valid; summary.InvalidRows = invalid; }
        }
    }

    private static void ValidateReferences(BulkSheet sheet, Dictionary<string, string?> row, int rowNumber, DbLookups lookups, HashSet<string> seen, BulkUploadReport report)
    {
        void Add(string col, string message) => report.Issues.Add(new BulkUploadIssue { Sheet = sheet.SheetName, Row = rowNumber, Column = col, Message = message });
        string? V(string k) => row.TryGetValue(k, out var v) ? v?.Trim() : null;

        bool ReleaseExists(string? art, string? ver)
        {
            var key = BuildReleaseKey(art, ver);
            return lookups.ExistingReleaseKeys.Contains(key) || lookups.NewReleaseKeys.Contains(key);
        }

        // Resolves artifactCode + versionNo + [structureNodeReference] +
        // statementReference to a statement token, adding the issue itself.
        string? Statement(string refColumn = "statementReference", string nodeColumn = "structureNodeReference")
        {
            var art = V("artifactCode"); var ver = V("versionNo");
            var node = V(nodeColumn); var stmt = V(refColumn);
            if (string.IsNullOrWhiteSpace(stmt)) return null;
            if (!ReleaseExists(art, ver))
            {
                Add("versionNo", $"Release {art} / {ver} is not defined in the Release sheet or in the database.");
                return null;
            }
            if (!string.IsNullOrWhiteSpace(node))
            {
                var nodeKey = BuildStatementNodeKey(art, ver, node, stmt);
                if (lookups.NewStatementNodeKeys.Contains(nodeKey)) return "new:" + nodeKey;
                if (lookups.StatementIdByNodeKey.TryGetValue(nodeKey, out var id)) return "db:" + id.ToString(CultureInfo.InvariantCulture);
                Add(refColumn, $"Statement '{stmt}' was not found under node '{node}' in release {art} / {ver} (SourceStatement sheet or database).");
                return null;
            }
            var relKey = BuildStatementKey(art, ver, stmt);
            var inFile = lookups.NewStatementKeyCounts.GetValueOrDefault(relKey, 0);
            var inDb = lookups.ExistingStatementKeyCounts.GetValueOrDefault(relKey, 0);
            if (inFile + inDb == 0)
            {
                Add(refColumn, $"Statement '{stmt}' was not found in release {art} / {ver} (SourceStatement sheet or database).");
                return null;
            }
            if (inFile + inDb > 1)
            {
                Add(refColumn, $"Statement '{stmt}' exists under more than one node in release {art} / {ver}. Fill structureNodeReference to say which one.");
                return null;
            }
            return inFile == 1
                ? "new:" + lookups.NewStatementNodeKeyByRelKey[relKey]
                : "db:" + lookups.StatementIdByKey[relKey].ToString(CultureInfo.InvariantCulture);
        }

        // Practice Code first (file, then database), then exact Practice Name.
        string? Practice(string column = "practice")
        {
            var reference = V(column);
            if (string.IsNullOrWhiteSpace(reference)) return null;
            if (lookups.NewPracticeTokenByCode.TryGetValue(reference, out var newToken)) return newToken;
            if (lookups.ExistingRequirementCodes.TryGetValue(reference, out var codeId)) return "db:" + codeId.ToString(CultureInfo.InvariantCulture);
            var newByName = lookups.NewPracticeTokensByName.TryGetValue(reference, out var list) ? list : new List<string>();
            var dbByName = lookups.ExistingRequirementNameCounts.GetValueOrDefault(reference, 0);
            if (newByName.Count + dbByName == 0)
            {
                Add(column, $"Practice '{reference}' does not match a Practice Code or Practice Name in the Practice sheet or the database.");
                return null;
            }
            if (newByName.Count + dbByName > 1)
            {
                Add(column, $"More than one Practice is named '{reference}'. Use the Practice Code instead.");
                return null;
            }
            return newByName.Count == 1 ? newByName[0] : "db:" + lookups.RequirementIdByName[reference].ToString(CultureInfo.InvariantCulture);
        }

        string? Obligation()
        {
            var name = V("obligationName");
            if (string.IsNullOrWhiteSpace(name)) return null;
            var inFile = lookups.NewObligationNameCounts.GetValueOrDefault(name, 0);
            var inDb = lookups.ExistingObligationNameCounts.GetValueOrDefault(name, 0);
            if (inFile + inDb == 0)
            {
                Add("obligationName", $"Obligation '{name}' is not on any Obligation sheet of this file and does not exist in the database.");
                return null;
            }
            if (inFile + inDb > 1)
            {
                Add("obligationName", $"Obligation name '{name}' is not unique (in this file or the database), so it cannot be referred to by name.");
                return null;
            }
            return inFile == 1 ? "new:" + name.ToLowerInvariant() : "db:" + lookups.ObligationIdByName[name].ToString(CultureInfo.InvariantCulture);
        }

        void CheckFrequency(string column)
        {
            var freq = V(column);
            if (!string.IsNullOrWhiteSpace(freq) && !lookups.FrequencyIdByKey.ContainsKey(freq!))
                Add(column, $"Frequency '{freq}' is not an active frequency (see ReferenceValues).");
        }

        if (sheet.ObligationTypeCode is not null)
        {
            ValidateObligationRow(sheet, V, Add, lookups, seen, CheckFrequency);
            return;
        }

        switch (sheet.SheetName)
        {
            case "Authority":
                {
                    var code = V("authorityCode") ?? "";
                    if (!seen.Add(code)) Add("authorityCode", "Duplicate authorityCode within this sheet.");
                    if (lookups.ExistingAuthorityCodes.Contains(code)) Add("authorityCode", "authorityCode already exists in the database.");
                    break;
                }
            case "Artifact":
                {
                    var code = V("artifactCode") ?? "";
                    if (!seen.Add(code)) Add("artifactCode", "Duplicate artifactCode within this sheet.");
                    if (lookups.ExistingArtifactCodes.Contains(code)) Add("artifactCode", "artifactCode already exists in the database.");
                    var auth = V("authorityCode") ?? "";
                    if (!lookups.ExistingAuthorityCodes.Contains(auth) && !lookups.NewAuthorityCodes.Contains(auth))
                        Add("authorityCode", $"authorityCode '{auth}' is not defined in the Authority sheet or in the database.");
                    break;
                }
            case "Release":
                {
                    var key = BuildReleaseKey(V("artifactCode"), V("versionNo"));
                    if (!seen.Add(key)) Add("versionNo", "Duplicate (artifactCode, versionNo) within this sheet.");
                    if (lookups.ExistingReleaseKeys.Contains(key)) Add("versionNo", "This (artifactCode, versionNo) already exists in the database.");
                    var art = V("artifactCode") ?? "";
                    if (!lookups.ExistingArtifactCodes.Contains(art) && !lookups.NewArtifactCodes.Contains(art))
                        Add("artifactCode", $"artifactCode '{art}' is not defined in the Artifact sheet or in the database.");
                    break;
                }
            case "SourceClassification":
                {
                    if (!ReleaseExists(V("artifactCode"), V("versionNo")))
                        Add("versionNo", "Release is not defined in the Release sheet or in the database.");
                    var code = V("classificationCode") ?? "";
                    if (code.IndexOfAny(new[] { '|', ';', ',' }) >= 0)
                        Add("classificationCode", "classificationCode must not contain | ; or , -- those separate codes on the SourceStatement sheet.");
                    var key = BuildReleaseKey(V("artifactCode"), V("versionNo")) + "||" + code.ToLowerInvariant();
                    if (!seen.Add(key)) Add("classificationCode", "Duplicate classificationCode within the same release.");
                    // The unique key (release_id, classification_code) ignores
                    // status, so a Retired code blocks the insert too.
                    if (lookups.ExistingClassificationKeysAnyStatus.Contains(key))
                        Add("classificationCode", "classificationCode already exists in this release (possibly Retired).");
                    break;
                }
            case "SourceStructure":
                {
                    if (!ReleaseExists(V("artifactCode"), V("versionNo")))
                        Add("versionNo", "Release is not defined in the Release sheet or in the database.");
                    var nodeKey = BuildNodeKey(V("artifactCode"), V("versionNo"), V("nodeReference"));
                    if (!seen.Add(nodeKey)) Add("nodeReference", "Duplicate nodeReference within the same release.");
                    if (lookups.ExistingNodeKeys.Contains(nodeKey)) Add("nodeReference", "nodeReference already exists in this release.");
                    var parent = V("parentNodeReference");
                    if (!string.IsNullOrWhiteSpace(parent))
                    {
                        var parentKey = BuildNodeKey(V("artifactCode"), V("versionNo"), parent);
                        if (!lookups.ExistingNodeKeys.Contains(parentKey) && !lookups.NewNodeKeys.Contains(parentKey))
                            Add("parentNodeReference", $"parentNodeReference '{parent}' must exist in the same release (in this file or the database).");
                        if (string.Equals(parent, V("nodeReference"), StringComparison.OrdinalIgnoreCase))
                            Add("parentNodeReference", "A node cannot be its own parent.");
                    }
                    break;
                }
            case "SourceStatement":
                {
                    if (!ReleaseExists(V("artifactCode"), V("versionNo")))
                        Add("versionNo", "Release is not defined in the Release sheet or in the database.");
                    var nodeKey = BuildNodeKey(V("artifactCode"), V("versionNo"), V("structureNodeReference"));
                    if (!lookups.ExistingNodeKeys.Contains(nodeKey) && !lookups.NewNodeKeys.Contains(nodeKey))
                        Add("structureNodeReference", "structureNodeReference must exist in the same release (SourceStructure sheet or database).");
                    // Scoped to the node, not the release (migration 061).
                    var stmtNodeKey = BuildStatementNodeKey(V("artifactCode"), V("versionNo"), V("structureNodeReference"), V("statementReference"));
                    if (!seen.Add(stmtNodeKey))
                        Add("statementReference", "Duplicate statementReference under this structureNodeReference.");
                    if (lookups.StatementIdByNodeKey.ContainsKey(stmtNodeKey))
                        Add("statementReference", "statementReference already exists under this structureNodeReference.");
                    // 079: a delimited list; each code checked on its own,
                    // against the database AND the SourceClassification sheet.
                    var seenClassification = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var code in SplitClassificationCodes(V("classificationCode")))
                    {
                        if (!seenClassification.Add(code))
                        {
                            Add("classificationCode", $"classificationCode '{code}' is listed more than once.");
                            continue;
                        }
                        var classKey = BuildReleaseKey(V("artifactCode"), V("versionNo")) + "||" + code.ToLowerInvariant();
                        if (!lookups.ClassificationIdByKey.ContainsKey(classKey) && !lookups.NewClassificationKeys.Contains(classKey))
                            Add("classificationCode", $"classificationCode '{code}' is not a classification of this release (SourceClassification sheet or database).");
                    }
                    break;
                }
            case "Practice":
                {
                    var code = V("requirementCode");
                    if (!string.IsNullOrWhiteSpace(code))
                    {
                        if (!seen.Add("code||" + code)) Add("requirementCode", "Duplicate requirementCode within this sheet.");
                        // requirement_code is UNIQUE regardless of status.
                        if (lookups.RequirementCodesAnyStatus.Contains(code!))
                            Add("requirementCode", "requirementCode already exists in the database (possibly Retired).");
                    }
                    var name = V("requirementName") ?? "";
                    if (lookups.ExistingRequirementNameCounts.ContainsKey(name))
                        Add("requirementName", $"A Practice named '{name}' already exists in the database. Use a different name or map the existing one.");
                    break;
                }
            case "PracticeSourceStatementMapping":
                {
                    var practice = Practice();
                    var stmt = Statement();
                    if (practice is null || stmt is null) break;
                    if (!seen.Add(stmt + "|" + practice)) Add("statementReference", "Duplicate (Practice, statement) pair within this sheet.");
                    row[TokPractice] = practice;
                    row[TokStatement] = stmt;
                    lookups.NewPracticeStatementLinks.Add(stmt + "|" + practice);
                    break;
                }
            case "ObligationEvidence":
                {
                    var obligation = Obligation();
                    var evCode = V("evidenceTypeCode") ?? "";
                    if (!lookups.EvidenceTypeIdByCode.ContainsKey(evCode))
                        Add("evidenceTypeCode", $"evidenceTypeCode '{evCode}' is not the code or name of an active evidence type (see ReferenceValues).");
                    CheckFrequency("assuranceFrequency");
                    var cadence = V("evidenceCadence");
                    if (!string.IsNullOrWhiteSpace(cadence) && lookups.EvidenceCadences.Count > 0
                        && !lookups.EvidenceCadences.Contains(cadence!))
                        Add("evidenceCadence", $"evidenceCadence must be one of: {string.Join(", ", lookups.EvidenceCadences)}.");
                    if (obligation is null) break;
                    row[TokObligation] = obligation;
                    var key = obligation + "||" + evCode.ToLowerInvariant() + "||" + (V("assuranceFrequency") ?? "").ToLowerInvariant();
                    if (!seen.Add(key)) Add("evidenceTypeCode", "Duplicate (obligationName, evidenceTypeCode, assuranceFrequency) within this sheet.");
                    break;
                }
            case "ObligationStatementMapping":
                {
                    var obligation = Obligation();
                    var stmt = Statement();
                    if (obligation is null || stmt is null) break;
                    if (!seen.Add(obligation + "|" + stmt)) Add("statementReference", "Duplicate (obligation, statement) pair within this sheet.");
                    row[TokObligation] = obligation;
                    row[TokStatement] = stmt;
                    break;
                }
            case "PracticeObligationMapping":
                {
                    var obligation = Obligation();
                    var practice = Practice();
                    var stmt = Statement();
                    if (obligation is null || practice is null || stmt is null) break;
                    // The matrix rows are the (Practice, Statement) pairs the
                    // Practice side declared; an obligation can only be
                    // assigned inside one of them (074 / 088).
                    var link = stmt + "|" + practice;
                    if (!lookups.NewPracticeStatementLinks.Contains(link) && !lookups.ExistingPracticeStatementLinks.Contains(link))
                        Add("practice", $"Practice '{V("practice")}' is not mapped to statement '{V("statementReference")}'. Add the pair on the PracticeSourceStatementMapping sheet first.");
                    if (!seen.Add(obligation + "|" + link)) Add("obligationName", "Duplicate (obligation, Practice, statement) row within this sheet.");
                    row[TokObligation] = obligation;
                    row[TokPractice] = practice;
                    row[TokStatement] = stmt;
                    break;
                }
        }
    }

    private static void ValidateObligationRow(BulkSheet sheet, Func<string, string?> V, Action<string, string> Add,
                                              DbLookups lookups, HashSet<string> seen, Action<string> checkFrequency)
    {
        var name = V("obligationName") ?? "";
        if (name.Length > 0)
        {
            if (lookups.NewObligationNameCounts.GetValueOrDefault(name, 0) > 1)
                Add("obligationName", $"Obligation name '{name}' appears more than once across the Obligation sheets. Names must be unique.");
            if (lookups.ExistingObligationNameCounts.ContainsKey(name))
                Add("obligationName", $"An active obligation named '{name}' already exists in the database.");
        }
        if (!lookups.ObligationTypeIdByCode.ContainsKey(sheet.ObligationTypeCode!))
            Add("obligationName", $"Obligation type '{sheet.ObligationTypeCode}' is not active in obligation_type_master on this database.");

        switch (sheet.ObligationTypeCode)
        {
            case "Execution":
                checkFrequency("executionFrequency");
                break;
            case "Assurance":
                checkFrequency("assuranceFrequency");
                break;
            case "EventResponse":
                {
                    var domain = V("eventDomain"); var ev = V("event");
                    if (!string.IsNullOrWhiteSpace(domain) && !string.IsNullOrWhiteSpace(ev)
                        && !lookups.EventIdByKey.ContainsKey(EventKey(domain, ev)))
                        Add("event", $"'{ev}' is not an active event under '{domain}' (see ReferenceValues).");
                    var sla = V("slaDays");
                    if (long.TryParse(sla, NumberStyles.Integer, CultureInfo.InvariantCulture, out var days) && (days < 0 || days > 3650))
                        Add("slaDays", "slaDays must be between 0 and 3650.");
                    break;
                }
        }
    }

    // ==========================================================================
    // Commit -- direct INSERTs, all inside one SqlTransaction.
    // ==========================================================================
    private async Task<Dictionary<string, int>> InsertAllAsync(SqlConnection conn, SqlTransaction tx,
        Dictionary<string, List<Dictionary<string, string?>>> parsed, DbLookups lookups, string enteredBy, CancellationToken ct)
    {
        List<Dictionary<string, string?>> Rows(string sheet) => parsed.GetValueOrDefault(sheet) ?? new();
        object Db(string? value) => string.IsNullOrWhiteSpace(value) ? DBNull.Value : value.Trim();
        object DbId(long? value) => value is null ? DBNull.Value : value.Value;

        var counts = new Dictionary<string, int>();
        void Count(string key, int n = 1) { if (n > 0) counts[key] = counts.GetValueOrDefault(key, 0) + n; }

        var newAuth = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var newArt = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var newRelease = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var newClassification = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var newNode = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var newStatementByNodeKey = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var newRequirementByToken = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var newObligationByName = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        var activeStatusId = lookups.ActiveStatusId;

        long ResolveAuthorityId(string? code)
        {
            code = (code ?? "").Trim();
            if (newAuth.TryGetValue(code, out var id)) return id;
            return lookups.AuthorityIdByCode.TryGetValue(code, out var existing) ? existing : 0;
        }
        long ResolveArtifactId(string? code)
        {
            code = (code ?? "").Trim();
            if (newArt.TryGetValue(code, out var id)) return id;
            return lookups.ArtifactIdByCode.TryGetValue(code, out var existing) ? existing : 0;
        }
        long ResolveReleaseId(string? artifactCode, string? versionNo)
        {
            var key = BuildReleaseKey(artifactCode, versionNo);
            if (newRelease.TryGetValue(key, out var id)) return id;
            return lookups.ReleaseIdByKey.TryGetValue(key, out var existing) ? existing : 0;
        }
        long ResolveNodeId(string? artifactCode, string? versionNo, string? nodeReference)
        {
            var key = BuildNodeKey(artifactCode, versionNo, nodeReference);
            if (newNode.TryGetValue(key, out var id)) return id;
            return lookups.NodeIdByKey.TryGetValue(key, out var existing) ? existing : 0;
        }
        static long FromDbToken(string token) => long.Parse(token.AsSpan(3), NumberStyles.Integer, CultureInfo.InvariantCulture);
        long StatementId(string? token) =>
            token is null ? 0
            : token.StartsWith("db:", StringComparison.Ordinal) ? FromDbToken(token)
            : newStatementByNodeKey.TryGetValue(token[4..], out var id) ? id : 0;
        long RequirementId(string? token) =>
            token is null ? 0
            : token.StartsWith("db:", StringComparison.Ordinal) ? FromDbToken(token)
            : newRequirementByToken.TryGetValue(token, out var id) ? id : 0;
        long ObligationId(string? token) =>
            token is null ? 0
            : token.StartsWith("db:", StringComparison.Ordinal) ? FromDbToken(token)
            : newObligationByName.TryGetValue(token[4..], out var id) ? id : 0;
        long? FrequencyId(string? key) =>
            !string.IsNullOrWhiteSpace(key) && lookups.FrequencyIdByKey.TryGetValue(key.Trim(), out var fid) ? fid : null;
        static long Require(long id, string what, Dictionary<string, string?> row) =>
            id > 0 ? id : throw new InvalidOperationException($"Could not resolve {what} for row {row["__row"]} after validation.");

        // ---- Authority ----
        foreach (var row in Rows("Authority"))
        {
            var id = await ExecScalarAsync(conn, tx, ct,
                @"INSERT INTO GRAC_New.authority(authority_name,authority_code,description,jurisdiction,website,status,entered_by,entered_dt)
                  VALUES(@name,@code,@desc,@juris,@site,'Active',@by,SYSUTCDATETIME());
                  SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                new Dictionary<string, object?>
                {
                    ["@name"] = Db(row["authorityName"]),
                    ["@code"] = Db(row["authorityCode"]),
                    ["@desc"] = Db(row["description"]),
                    ["@juris"] = Db(row["jurisdiction"]),
                    ["@site"] = Db(row["website"]),
                    ["@by"] = enteredBy
                });
            newAuth[(row["authorityCode"] ?? "").Trim()] = id;
        }
        Count("authorities", newAuth.Count);

        // ---- Artifact ----
        foreach (var row in Rows("Artifact"))
        {
            var id = await ExecScalarAsync(conn, tx, ct,
                @"INSERT INTO GRAC_New.artifact(authority_id,artifact_name,artifact_code,description,artifact_category,industry,jurisdiction,status,entered_by,entered_dt)
                  VALUES(@auth,@name,@code,@desc,@cat,@ind,@juris,'Active',@by,SYSUTCDATETIME());
                  SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                new Dictionary<string, object?>
                {
                    ["@auth"] = Require(ResolveAuthorityId(row["authorityCode"]), "authorityCode", row),
                    ["@name"] = Db(row["artifactName"]),
                    ["@code"] = Db(row["artifactCode"]),
                    ["@desc"] = Db(row["description"]),
                    ["@cat"]  = Db(row["artifactCategory"]),
                    ["@ind"]  = Db(row["industry"]),
                    ["@juris"]= Db(row["jurisdiction"]),
                    ["@by"]   = enteredBy
                });
            newArt[(row["artifactCode"] ?? "").Trim()] = id;
        }
        Count("artifacts", newArt.Count);

        // ---- Release ----
        foreach (var row in Rows("Release"))
        {
            var status = string.Equals(row["releaseStatus"]?.Trim(), "Active", StringComparison.OrdinalIgnoreCase) ? "Active" : "Draft";
            var id = await ExecScalarAsync(conn, tx, ct,
                @"INSERT INTO GRAC_New.release(artifact_id,version_no,effective_dt,end_dt,release_notes,status,entered_by,entered_dt)
                  VALUES(@art,@ver,@eff,@end,@notes,@status,@by,SYSUTCDATETIME());
                  SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                new Dictionary<string, object?>
                {
                    ["@art"] = Require(ResolveArtifactId(row["artifactCode"]), "artifactCode", row),
                    ["@ver"] = Db(row["versionNo"]),
                    ["@eff"] = ParseDate(row["effectiveDate"]),
                    ["@end"] = ParseDate(row["endDate"]),
                    ["@notes"] = Db(row["releaseNotes"]),
                    ["@status"] = status,
                    ["@by"] = enteredBy
                });
            newRelease[BuildReleaseKey(row["artifactCode"], row["versionNo"])] = id;
        }
        Count("releases", newRelease.Count);

        // ---- SourceClassification (statement_classification) ----
        foreach (var row in Rows("SourceClassification"))
        {
            var id = await ExecScalarAsync(conn, tx, ct,
                @"INSERT INTO GRAC_New.statement_classification(release_id,classification_code,classification_scheme,classification_name,description,display_order,status,entered_by,entered_dt)
                  VALUES(@rel,@code,@scheme,@name,@desc,@ord,'Active',@by,SYSUTCDATETIME());
                  SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                new Dictionary<string, object?>
                {
                    ["@rel"] = Require(ResolveReleaseId(row["artifactCode"], row["versionNo"]), "release", row),
                    ["@code"] = Db(row["classificationCode"]),
                    ["@scheme"] = Db(row["classificationScheme"]),
                    ["@name"] = Db(row["classificationName"]),
                    ["@desc"] = Db(row["description"]),
                    ["@ord"] = ParseLong(row["displayOrder"]) ?? 0,
                    ["@by"] = enteredBy
                });
            newClassification[BuildReleaseKey(row["artifactCode"], row["versionNo"]) + "||" + (row["classificationCode"] ?? "").Trim().ToLowerInvariant()] = id;
        }
        Count("statement-classifications", newClassification.Count);

        // ---- SourceStructure -- parents before children (wave loop) ----
        var pending = new List<Dictionary<string, string?>>(Rows("SourceStructure"));
        var safety = 0;
        while (pending.Count > 0 && safety++ < 20000)
        {
            var progressed = false;
            for (var i = pending.Count - 1; i >= 0; i--)
            {
                var row = pending[i];
                var parentRef = row["parentNodeReference"];
                if (!string.IsNullOrWhiteSpace(parentRef))
                {
                    var pKey = BuildNodeKey(row["artifactCode"], row["versionNo"], parentRef);
                    if (!newNode.ContainsKey(pKey) && !lookups.NodeIdByKey.ContainsKey(pKey)) continue; // wait for parent
                }
                var parentId = string.IsNullOrWhiteSpace(parentRef)
                    ? (object)DBNull.Value
                    : ResolveNodeId(row["artifactCode"], row["versionNo"], parentRef);
                var id = await ExecScalarAsync(conn, tx, ct,
                    @"INSERT INTO GRAC_New.source_structure_node(release_id,parent_node_id,node_level,node_type,node_reference,node_title,description,display_order,status,entered_by,entered_dt)
                      VALUES(@rel,@parent,@level,@type,@ref,@title,@desc,@ord,'Active',@by,SYSUTCDATETIME());
                      SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                    new Dictionary<string, object?>
                    {
                        ["@rel"] = Require(ResolveReleaseId(row["artifactCode"], row["versionNo"]), "release", row),
                        ["@parent"] = parentId,
                        ["@level"] = ParseLong(row["nodeLevel"]) ?? 1,
                        ["@type"] = Db(row["nodeType"]),
                        ["@ref"] = Db(row["nodeReference"]),
                        ["@title"] = Db(row["nodeTitle"]),
                        ["@desc"] = Db(row["description"]),
                        ["@ord"] = ParseLong(row["displayOrder"]) ?? 0,
                        ["@by"] = enteredBy
                    });
                newNode[BuildNodeKey(row["artifactCode"], row["versionNo"], row["nodeReference"])] = id;
                pending.RemoveAt(i);
                progressed = true;
            }
            if (!progressed) throw new InvalidOperationException("SourceStructure: unresolved parentNodeReference chain (circular or missing).");
        }
        Count("source-structure", newNode.Count);

        // ---- SourceStatement + its classifications (079 junction) ----
        var classificationLinks = 0;
        foreach (var row in Rows("SourceStatement"))
        {
            var releaseKey = BuildReleaseKey(row["artifactCode"], row["versionNo"]);
            var id = await ExecScalarAsync(conn, tx, ct,
                @"INSERT INTO GRAC_New.framework_statement(release_id,structure_node_id,statement_reference,statement_title,statement_text,statement_type,remarks,display_order,status,entered_by,entered_dt)
                  VALUES(@rel,@node,@ref,@title,@text,@type,@rem,@ord,'Active',@by,SYSUTCDATETIME());
                  SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                new Dictionary<string, object?>
                {
                    ["@rel"] = Require(ResolveReleaseId(row["artifactCode"], row["versionNo"]), "release", row),
                    ["@node"] = Require(ResolveNodeId(row["artifactCode"], row["versionNo"], row["structureNodeReference"]), "structureNodeReference", row),
                    ["@ref"] = Db(row["statementReference"]),
                    ["@title"] = Db(row["statementTitle"]),
                    ["@text"] = Db(row["statementText"]),
                    ["@type"] = Db(row["statementType"]),
                    ["@rem"] = Db(row["remarks"]),
                    ["@ord"] = ParseLong(row["displayOrder"]) ?? 0,
                    ["@by"] = enteredBy
                });
            var classificationIds = SplitClassificationCodes(row["classificationCode"])
                .Select(code => releaseKey + "||" + code.ToLowerInvariant())
                .Select(key => newClassification.TryGetValue(key, out var nid) ? nid
                             : lookups.ClassificationIdByKey.TryGetValue(key, out var eid) ? eid : 0)
                .Where(cid => cid > 0)
                .Distinct()
                .ToList();
            foreach (var classificationId in classificationIds)
            {
                await ExecScalarAsync(conn, tx, ct,
                    @"INSERT INTO GRAC_New.framework_statement_classification_map(framework_statement_id,statement_classification_id,status,entered_by,entered_dt)
                      VALUES(@stmt,@class,'Active',@by,SYSUTCDATETIME());
                      SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                    new Dictionary<string, object?> { ["@stmt"] = id, ["@class"] = classificationId, ["@by"] = enteredBy });
                classificationLinks++;
            }
            newStatementByNodeKey[BuildStatementNodeKey(row["artifactCode"], row["versionNo"], row["structureNodeReference"], row["statementReference"])] = id;
        }
        Count("framework-statements", newStatementByNodeKey.Count);
        Count("statement-classification-links", classificationLinks);

        // ---- Practice (requirement) -- blank code -> next PR-### (050) ----
        var practiceRows = Rows("Practice");
        if (practiceRows.Count > 0)
        {
            // Same generator as cm_manage_repository's 'requirements' branch
            // (050): continue after the highest PR-### in the table, read
            // under UPDLOCK + HOLDLOCK so a concurrent screen save cannot
            // claim the same number.  Codes typed into this file count too.
            var next = await ExecScalarAsync(conn, tx, ct,
                @"SELECT CAST(ISNULL(MAX(CASE WHEN requirement_code LIKE 'PR-[0-9]%'
                                             THEN TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50)) END), 0) AS BIGINT)
                  FROM GRAC_New.requirement WITH (UPDLOCK, HOLDLOCK);",
                new Dictionary<string, object?>());
            var used = new HashSet<string>(lookups.RequirementCodesAnyStatus, StringComparer.OrdinalIgnoreCase);
            foreach (var row in practiceRows)
            {
                var code = row["requirementCode"]?.Trim();
                if (string.IsNullOrEmpty(code)) continue;
                used.Add(code);
                if (code.StartsWith("PR-", StringComparison.OrdinalIgnoreCase)
                    && long.TryParse(code.AsSpan(3), NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) && n > next)
                    next = n;
            }
            var generated = 0;
            foreach (var row in practiceRows)
            {
                var code = row["requirementCode"]?.Trim();
                if (string.IsNullOrEmpty(code))
                {
                    do { next++; code = "PR-" + next.ToString("000", CultureInfo.InvariantCulture); } while (!used.Add(code));
                    generated++;
                }
                var id = await ExecScalarAsync(conn, tx, ct,
                    @"INSERT INTO GRAC_New.requirement(requirement_code,requirement_name,requirement_statement,objective,keywords,status,entered_by,entered_dt)
                      VALUES(@code,@name,@stmt,@obj,@kw,'Active',@by,SYSUTCDATETIME());
                      SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                    new Dictionary<string, object?>
                    {
                        ["@code"] = code,
                        ["@name"] = Db(row["requirementName"]),
                        ["@stmt"] = Db(row["requirementStatement"]),
                        ["@obj"] = Db(row["objective"]),
                        ["@kw"] = Db(row["keywords"]),
                        ["@by"] = enteredBy
                    });
                newRequirementByToken["new:p" + row["__row"]] = id;
            }
            Count("requirements", newRequirementByToken.Count);
            Count("requirements (codes generated)", generated);
        }

        // ---- PracticeSourceStatementMapping (framework_statement_requirement_map) ----
        // UNIQUE(framework_statement_id, requirement_id) ignores status, so a
        // Retired pair is reactivated rather than inserted again.
        var psmWritten = 0; var psmSkipped = 0;
        foreach (var row in Rows("PracticeSourceStatementMapping"))
        {
            var n = await ExecScalarAsync(conn, tx, ct,
                @"DECLARE @n BIGINT = 0;
                  IF NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement_requirement_map WHERE framework_statement_id=@stmt AND requirement_id=@req AND status='Active')
                  BEGIN
                      UPDATE TOP(1) GRAC_New.framework_statement_requirement_map
                         SET status='Active', updated_by=@by, updated_dt=SYSUTCDATETIME()
                       WHERE framework_statement_id=@stmt AND requirement_id=@req;
                      IF @@ROWCOUNT = 0
                          INSERT INTO GRAC_New.framework_statement_requirement_map(framework_statement_id,requirement_id,status,entered_by,entered_dt)
                          VALUES(@stmt,@req,'Active',@by,SYSUTCDATETIME());
                      SET @n = 1;
                  END
                  SELECT @n;",
                new Dictionary<string, object?>
                {
                    ["@stmt"] = Require(StatementId(row.GetValueOrDefault(TokStatement)), "statement", row),
                    ["@req"] = Require(RequirementId(row.GetValueOrDefault(TokPractice)), "practice", row),
                    ["@by"] = enteredBy
                });
            if (n > 0) psmWritten++; else psmSkipped++;
        }
        Count("source-control-mappings", psmWritten);
        Count("source-control-mappings (already existed)", psmSkipped);

        // ---- Typed Obligation sheets (requirement_obligation + type detail) ----
        foreach (var sheet in BulkUploadSchema.ObligationSheets)
        {
            var typeId = lookups.ObligationTypeIdByCode[sheet.ObligationTypeCode!];
            var inserted = 0;
            foreach (var row in Rows(sheet.SheetName))
            {
                // Only Execution carries a master-level frequency -- the
                // Obligation Master form sends executionFrequencyId for it.
                long? masterFreqId = sheet.ObligationTypeCode == "Execution" ? FrequencyId(row["executionFrequency"]) : null;
                string? masterFreqLabel = masterFreqId is { } mf && lookups.FrequencyLabelById.TryGetValue(mf, out var lbl) ? lbl : null;
                var obligationId = await ExecScalarAsync(conn, tx, ct,
                    @"INSERT INTO GRAC_New.requirement_obligation(obligation_name,obligation_text,execution_frequency_id,frequency_type,retention_requirement,remarks,keywords,obligation_type_id,status_id,status,entered_by,entered_dt)
                      VALUES(@name,@text,@fid,@ftext,@ret,@rem,@kw,@type,@sid,'Active',@by,SYSUTCDATETIME());
                      SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                    new Dictionary<string, object?>
                    {
                        ["@name"] = Db(row["obligationName"]),
                        ["@text"] = Db(row["obligationDescription"]),
                        ["@fid"] = DbId(masterFreqId),
                        ["@ftext"] = Db(masterFreqLabel),
                        ["@ret"] = Db(row["retentionRequirement"]),
                        ["@rem"] = Db(row["remarks"]),
                        ["@kw"] = Db(row["keywords"]),
                        ["@type"] = typeId,
                        ["@sid"] = DbId(activeStatusId),
                        ["@by"] = enteredBy
                    });

                var (sql, parameters) = sheet.ObligationTypeCode switch
                {
                    "State" => (
                        @"INSERT INTO GRAC_New.obligation_state_rule(obligation_id,attribute,operator,value,unit,tolerance,remarks,status,entered_by)
                          VALUES(@ob,@attr,@op,@val,@unit,@tol,NULL,'Active',@by);",
                        new Dictionary<string, object?>
                        {
                            ["@attr"] = Db(row["attribute"]), ["@op"] = Db(row["operator"]), ["@val"] = Db(row["value"]),
                            ["@unit"] = Db(row["unit"]), ["@tol"] = Db(row["tolerance"])
                        }),
                    "Execution" => (
                        @"INSERT INTO GRAC_New.obligation_execution_spec(obligation_id,action,execution_frequency_id,trigger_condition,responsible_party,due_within,remarks,status,entered_by)
                          VALUES(@ob,@action,@fid,@trig,@party,@due,NULL,'Active',@by);",
                        new Dictionary<string, object?>
                        {
                            ["@action"] = Db(row["action"]), ["@fid"] = DbId(masterFreqId), ["@trig"] = Db(row["triggerCondition"]),
                            ["@party"] = Db(row["responsibleParty"]), ["@due"] = Db(row["dueWithin"])
                        }),
                    // 086: Assurance is scheduled only.
                    "Assurance" => (
                        @"INSERT INTO GRAC_New.obligation_assurance_spec(obligation_id,verification_method,scope,assurance_frequency_id,assurance_party,trigger_mode,event_type_id,sla_days,remarks,status,entered_by)
                          VALUES(@ob,@vm,@scope,@fid,@party,'Scheduled',NULL,NULL,NULL,'Active',@by);",
                        new Dictionary<string, object?>
                        {
                            ["@vm"] = Db(row["verificationMethod"]), ["@scope"] = Db(row["scope"]),
                            ["@fid"] = DbId(FrequencyId(row["assuranceFrequency"])), ["@party"] = Db(row["assuranceParty"])
                        }),
                    // 086: the event comes from event_type_master, the deadline
                    // is in days; trigger_event / sla_value / sla_unit retired.
                    "EventResponse" => (
                        @"INSERT INTO GRAC_New.obligation_event_response(obligation_id,trigger_event,response_action,sla_value,sla_unit,escalation_path,remarks,status,entered_by,event_type_id,sla_days)
                          VALUES(@ob,NULL,@resp,NULL,NULL,@esc,NULL,'Active',@by,@evt,@days);",
                        new Dictionary<string, object?>
                        {
                            ["@resp"] = Db(row["responseAction"]), ["@esc"] = Db(row["escalationPath"]),
                            ["@evt"] = lookups.EventIdByKey[EventKey(row["eventDomain"], row["event"])],
                            ["@days"] = ParseLong(row["slaDays"]) is { } d ? d : DBNull.Value
                        }),
                    "Constraint" => (
                        @"INSERT INTO GRAC_New.obligation_constraint_rule(obligation_id,prohibited_condition,scope,exception_policy,remarks,status,entered_by)
                          VALUES(@ob,@cond,@scope,@exc,NULL,'Active',@by);",
                        new Dictionary<string, object?>
                        {
                            ["@cond"] = Db(row["prohibitedCondition"]), ["@scope"] = Db(row["scope"]), ["@exc"] = Db(row["exceptionPolicy"])
                        }),
                    _ => throw new InvalidOperationException($"Unsupported obligation type {sheet.ObligationTypeCode}.")
                };
                parameters["@ob"] = obligationId;
                parameters["@by"] = enteredBy;
                await ExecScalarAsync(conn, tx, ct, sql + " SELECT CAST(0 AS BIGINT);", parameters);

                newObligationByName[(row["obligationName"] ?? "").Trim().ToLowerInvariant()] = obligationId;
                inserted++;
            }
            Count("obligations (" + sheet.ObligationTypeCode + ")", inserted);
        }

        // ---- ObligationEvidence (requirement_obligation_evidence) ----
        var evidenceCount = 0;
        foreach (var row in Rows("ObligationEvidence"))
        {
            var cadence = row["evidenceCadence"]?.Trim();
            cadence = string.IsNullOrEmpty(cadence)
                ? "Recurring"
                : lookups.EvidenceCadences.FirstOrDefault(c => c.Equals(cadence, StringComparison.OrdinalIgnoreCase)) ?? cadence;
            await ExecScalarAsync(conn, tx, ct,
                @"INSERT INTO GRAC_New.requirement_obligation_evidence(obligation_id,evidence_type_id,frequency_id,retention_requirement,remarks,evidence_cadence,status_id,status,entered_by,entered_dt)
                  VALUES(@ob,@ev,@fq,@ret,@rem,@cad,@sid,'Active',@by,SYSUTCDATETIME());
                  SELECT CAST(SCOPE_IDENTITY() AS BIGINT);",
                new Dictionary<string, object?>
                {
                    ["@ob"] = Require(ObligationId(row.GetValueOrDefault(TokObligation)), "obligation", row),
                    ["@ev"] = lookups.EvidenceTypeIdByCode[(row["evidenceTypeCode"] ?? "").Trim()],
                    ["@fq"] = DbId(FrequencyId(row["assuranceFrequency"])),
                    ["@ret"] = Db(row["retentionRequirement"]),
                    ["@rem"] = Db(row["remarks"]),
                    ["@cad"] = cadence,
                    ["@sid"] = DbId(activeStatusId),
                    ["@by"] = enteredBy
                });
            evidenceCount++;
        }
        Count("obligation-evidence", evidenceCount);

        // Obligation <-> Statement (056).  UNIQUE on the bare pair, so a
        // Retired row is reactivated.  Returns 1 when something was written.
        async Task<bool> DeclareObligationStatementAsync(long obligationId, long statementId)
        {
            var n = await ExecScalarAsync(conn, tx, ct,
                @"DECLARE @n BIGINT = 0;
                  IF NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_framework_statement_map WHERE obligation_id=@ob AND framework_statement_id=@stmt AND status='Active')
                  BEGIN
                      UPDATE GRAC_New.obligation_framework_statement_map
                         SET status='Active', updated_by=@by, updated_dt=SYSUTCDATETIME()
                       WHERE obligation_id=@ob AND framework_statement_id=@stmt;
                      IF @@ROWCOUNT = 0
                          INSERT INTO GRAC_New.obligation_framework_statement_map(obligation_id,framework_statement_id,status,entered_by)
                          VALUES(@ob,@stmt,'Active',@by);
                      SET @n = 1;
                  END
                  SELECT @n;",
                new Dictionary<string, object?> { ["@ob"] = obligationId, ["@stmt"] = statementId, ["@by"] = enteredBy });
            return n > 0;
        }

        // ---- ObligationStatementMapping ----
        var osmWritten = 0; var osmSkipped = 0;
        foreach (var row in Rows("ObligationStatementMapping"))
        {
            var written = await DeclareObligationStatementAsync(
                Require(ObligationId(row.GetValueOrDefault(TokObligation)), "obligation", row),
                Require(StatementId(row.GetValueOrDefault(TokStatement)), "statement", row));
            if (written) osmWritten++; else osmSkipped++;
        }
        Count("obligation-statement-mappings", osmWritten);
        Count("obligation-statement-mappings (already existed)", osmSkipped);

        // ---- PracticeObligationMapping (obligation_requirement_release_map) ----
        // The release is the statement's own (088); unique among Active rows
        // on (requirement, release, statement, obligation) since 021.
        var pomWritten = 0; var pomSkipped = 0; var autoDeclared = 0;
        foreach (var row in Rows("PracticeObligationMapping"))
        {
            var obligationId = Require(ObligationId(row.GetValueOrDefault(TokObligation)), "obligation", row);
            var statementId = Require(StatementId(row.GetValueOrDefault(TokStatement)), "statement", row);
            var n = await ExecScalarAsync(conn, tx, ct,
                @"DECLARE @n BIGINT = 0;
                  IF NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_requirement_release_map
                                WHERE obligation_id=@ob AND requirement_id=@req AND release_id=@rel
                                  AND framework_statement_id=@stmt AND status='Active')
                  BEGIN
                      INSERT INTO GRAC_New.obligation_requirement_release_map(obligation_id,requirement_id,release_id,framework_statement_id,status,entered_by)
                      VALUES(@ob,@req,@rel,@stmt,'Active',@by);
                      SET @n = 1;
                  END
                  SELECT @n;",
                new Dictionary<string, object?>
                {
                    ["@ob"] = obligationId,
                    ["@req"] = Require(RequirementId(row.GetValueOrDefault(TokPractice)), "practice", row),
                    ["@rel"] = Require(ResolveReleaseId(row["artifactCode"], row["versionNo"]), "release", row),
                    ["@stmt"] = statementId,
                    ["@by"] = enteredBy
                });
            if (n > 0) pomWritten++; else pomSkipped++;
            // An obligation assigned on a statement must also be declared
            // against it, or the Obligation Master and the matrix disagree.
            if (await DeclareObligationStatementAsync(obligationId, statementId)) autoDeclared++;
        }
        Count("obligation-mappings", pomWritten);
        Count("obligation-mappings (already existed)", pomSkipped);
        Count("obligation-statement-mappings (added from Practice - Obligation Mapping)", autoDeclared);

        return counts;
    }

    // ==========================================================================
    // Helpers
    // ==========================================================================
    private static string BuildReleaseKey(string? artifactCode, string? versionNo) =>
        ((artifactCode ?? "").Trim() + "||" + (versionNo ?? "").Trim()).ToLowerInvariant();
    private static string BuildNodeKey(string? artifactCode, string? versionNo, string? nodeReference) =>
        (BuildReleaseKey(artifactCode, versionNo) + "||" + (nodeReference ?? "").Trim()).ToLowerInvariant();
    // Release + reference.  Post-061 this is NOT an identity -- two nodes in
    // one release may share a reference -- so it is only safe to resolve with
    // when the counts say it is unambiguous.
    private static string BuildStatementKey(string? artifactCode, string? versionNo, string? statementReference) =>
        (BuildReleaseKey(artifactCode, versionNo) + "||" + (statementReference ?? "").Trim()).ToLowerInvariant();

    // Release + node + reference.  This IS the identity of a statement after
    // migration 061.
    private static string BuildStatementNodeKey(string? artifactCode, string? versionNo,
                                                string? structureNodeReference, string? statementReference) =>
        (BuildNodeKey(artifactCode, versionNo, structureNodeReference)
         + "||" + (statementReference ?? "").Trim()).ToLowerInvariant();

    // Event domain + event, each by name or code.
    private static string EventKey(string? domain, string? ev) =>
        ((domain ?? "").Trim() + "||" + (ev ?? "").Trim()).ToLowerInvariant();

    // 079: classificationCode carries a list.  Pipe, semicolon and comma are
    // all accepted.  One code splits to a list of one.  (Also used by
    // SingleFormUploadService.)
    internal static List<string> SplitClassificationCodes(string? value) =>
        string.IsNullOrWhiteSpace(value)
            ? new List<string>()
            : value.Split(new[] { '|', ';', ',' }, StringSplitOptions.RemoveEmptyEntries)
                   .Select(part => part.Trim())
                   .Where(part => part.Length > 0)
                   .ToList();

    private static object ParseDate(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return DBNull.Value;
        return DateTime.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.None, out var dt) ? dt.Date : DBNull.Value;
    }

    private static long? ParseLong(string? value) =>
        long.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var v) ? v : null;

    private static async Task<long> ExecScalarAsync(SqlConnection conn, SqlTransaction tx, CancellationToken ct, string sql, Dictionary<string, object?> parameters)
    {
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.Transaction = tx;
        cmd.CommandTimeout = 120;
        foreach (var (name, value) in parameters)
        {
            var p = cmd.CreateParameter();
            p.ParameterName = name;
            p.Value = value ?? DBNull.Value;
            cmd.Parameters.Add(p);
        }
        var result = await cmd.ExecuteScalarAsync(ct);
        return result is null || result == DBNull.Value ? 0 : Convert.ToInt64(result, CultureInfo.InvariantCulture);
    }

    // ==========================================================================
    // DB access
    // ==========================================================================
    private SqlConnection OpenConnection()
    {
        var connectionString = GetConnectionString()
            ?? throw new InvalidOperationException("Configure ConnectionStrings:ControlManagement or the GRAC DbConnection and Password settings before using bulk upload.");
        var builder = new SqlConnectionStringBuilder(connectionString)
        {
            Encrypt = configuration.GetValue("Database:Encrypt", true),
            TrustServerCertificate = configuration.GetValue("Database:TrustServerCertificate", false)
        };
        return new SqlConnection(builder.ConnectionString);
    }

    private string? GetConnectionString()
    {
        var connectionString = configuration.GetConnectionString("ControlManagement");
        if (!string.IsNullOrWhiteSpace(connectionString)) return connectionString;
        var gracConnection = configuration.GetConnectionString("DbConnection");
        var encryptedPassword = configuration.GetConnectionString("Password");
        if (string.IsNullOrWhiteSpace(gracConnection) || string.IsNullOrWhiteSpace(encryptedPassword)) return null;
        var parts = encryptedPassword.Split('~', 2);
        if (parts.Length != 2) throw new InvalidOperationException("ConnectionStrings:Password must contain the GRAC encryption key and encrypted password.");
        return gracConnection + DecryptPassword(parts[1], parts[0]);
    }

    private static string DecryptPassword(string encryptedPassword, string key)
    {
        using var aes = Aes.Create();
        aes.Key = Encoding.UTF8.GetBytes(key.Substring(4, 32));
        aes.IV = Encoding.UTF8.GetBytes(key.ToLowerInvariant().Substring(4, 16));
        aes.Mode = CipherMode.CBC;
        aes.Padding = PaddingMode.PKCS7;
        using var decryptor = aes.CreateDecryptor(aes.Key, aes.IV);
        using var ms = new MemoryStream(Convert.FromBase64String(encryptedPassword));
        using var cs = new CryptoStream(ms, decryptor, CryptoStreamMode.Read);
        using var reader = new StreamReader(cs);
        return reader.ReadToEnd();
    }

    // Preload every reference we need for FK/uniqueness validation so we can
    // then validate the entire workbook in memory in one pass.
    private static async Task<DbLookups> LoadLookupsAsync(SqlConnection conn, SqlTransaction? tx, CancellationToken ct)
    {
        var lk = new DbLookups();
        async Task Read(string sql, Action<SqlDataReader> apply)
        {
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = sql;
            if (tx is not null) cmd.Transaction = tx;
            await using var reader = await cmd.ExecuteReaderAsync(ct);
            while (await reader.ReadAsync(ct)) apply(reader);
        }
        static long L(SqlDataReader r, int i) => Convert.ToInt64(r.GetValue(i), CultureInfo.InvariantCulture);
        static string S(SqlDataReader r, int i) => r.IsDBNull(i) ? "" : Convert.ToString(r.GetValue(i), CultureInfo.InvariantCulture)!.Trim();

        await Read("SELECT TOP 1 reference_option_id FROM GRAC_New.reference_option WHERE option_group='status-active' AND option_value='Active'", r =>
        {
            lk.ActiveStatusId = L(r, 0);
        });
        await Read("SELECT authority_id,authority_code FROM GRAC_New.authority WHERE status='Active'", r =>
        {
            var code = S(r, 1);
            lk.AuthorityIdByCode[code] = L(r, 0);
            lk.ExistingAuthorityCodes.Add(code);
        });
        await Read("SELECT artifact_id,artifact_code FROM GRAC_New.artifact WHERE status='Active'", r =>
        {
            var code = S(r, 1);
            lk.ArtifactIdByCode[code] = L(r, 0);
            lk.ExistingArtifactCodes.Add(code);
        });
        await Read(@"SELECT r.release_id,a.artifact_code,r.version_no
                     FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id=r.artifact_id
                     WHERE r.status IN ('Draft','Active')", r =>
        {
            var key = BuildReleaseKey(S(r, 1), S(r, 2));
            lk.ReleaseIdByKey[key] = L(r, 0);
            lk.ExistingReleaseKeys.Add(key);
        });
        await Read(@"SELECT n.structure_node_id,a.artifact_code,r.version_no,n.node_reference
                     FROM GRAC_New.source_structure_node n
                     JOIN GRAC_New.release r ON r.release_id=n.release_id
                     JOIN GRAC_New.artifact a ON a.artifact_id=r.artifact_id
                     WHERE n.status='Active'", r =>
        {
            var key = BuildNodeKey(S(r, 1), S(r, 2), S(r, 3));
            lk.NodeIdByKey[key] = L(r, 0);
            lk.ExistingNodeKeys.Add(key);
        });
        // Every status: the unique key (release_id, classification_code)
        // does not filter on status.
        await Read(@"SELECT sc.statement_classification_id,a.artifact_code,rl.version_no,sc.classification_code,sc.status
                     FROM GRAC_New.statement_classification sc
                     JOIN GRAC_New.release rl ON rl.release_id=sc.release_id
                     JOIN GRAC_New.artifact a ON a.artifact_id=rl.artifact_id", r =>
        {
            var key = BuildReleaseKey(S(r, 1), S(r, 2)) + "||" + S(r, 3).ToLowerInvariant();
            lk.ExistingClassificationKeysAnyStatus.Add(key);
            if (S(r, 4) == "Active") lk.ClassificationIdByKey[key] = L(r, 0);
        });
        // A statement's identity is (release, node, reference) after 061; the
        // release-level key is counted rather than trusted.
        await Read(@"SELECT fs.framework_statement_id,a.artifact_code,rl.version_no,fs.statement_reference,n.node_reference
                     FROM GRAC_New.framework_statement fs
                     JOIN GRAC_New.release rl ON rl.release_id=fs.release_id
                     JOIN GRAC_New.artifact a ON a.artifact_id=rl.artifact_id
                     JOIN GRAC_New.source_structure_node n ON n.structure_node_id=fs.structure_node_id
                     WHERE fs.status='Active'", r =>
        {
            var key = BuildStatementKey(S(r, 1), S(r, 2), S(r, 3));
            lk.StatementIdByKey[key] = L(r, 0);
            lk.ExistingStatementKeyCounts[key] = lk.ExistingStatementKeyCounts.GetValueOrDefault(key, 0) + 1;
            lk.StatementIdByNodeKey[BuildStatementNodeKey(S(r, 1), S(r, 2), S(r, 4), S(r, 3))] = L(r, 0);
        });
        await Read("SELECT requirement_id,requirement_code,requirement_name,status FROM GRAC_New.requirement", r =>
        {
            var code = S(r, 1);
            lk.RequirementCodesAnyStatus.Add(code);
            if (S(r, 3) != "Active") return;
            lk.ExistingRequirementCodes[code] = L(r, 0);
            var name = S(r, 2);
            if (name.Length == 0) return;
            lk.RequirementIdByName[name] = L(r, 0);
            lk.ExistingRequirementNameCounts[name] = lk.ExistingRequirementNameCounts.GetValueOrDefault(name, 0) + 1;
        });
        await Read(@"SELECT framework_statement_id, requirement_id FROM GRAC_New.framework_statement_requirement_map WHERE status='Active'", r =>
        {
            lk.ExistingPracticeStatementLinks.Add("db:" + L(r, 0).ToString(CultureInfo.InvariantCulture) + "|db:" + L(r, 1).ToString(CultureInfo.InvariantCulture));
        });
        // Obligation Master is global (post-019), referenced by name.
        await Read(@"SELECT obligation_id, obligation_name FROM GRAC_New.requirement_obligation WHERE status='Active' AND obligation_name IS NOT NULL", r =>
        {
            var name = S(r, 1);
            if (name.Length == 0) return;
            lk.ObligationIdByName[name] = L(r, 0);
            lk.ExistingObligationNameCounts[name] = lk.ExistingObligationNameCounts.GetValueOrDefault(name, 0) + 1;
        });
        await Read("SELECT obligation_type_id, type_code FROM GRAC_New.obligation_type_master WHERE status='Active'", r =>
        {
            lk.ObligationTypeIdByCode[S(r, 1)] = L(r, 0);
        });
        // Frequency options: both option_value and option_label resolve to the
        // same id so users may type either.
        await Read("SELECT reference_option_id, option_value, option_label FROM GRAC_New.reference_option WHERE option_group='frequency-types' AND status='Active' ORDER BY display_order, option_label", r =>
        {
            var id = L(r, 0);
            var value = S(r, 1);
            var label = S(r, 2);
            lk.FrequencyIdByKey[value] = id;
            lk.FrequencyIdByKey[label] = id;
            lk.FrequencyLabelById[id] = label;
            lk.FrequencyOptions.Add((value, label));
        });
        await Read("SELECT option_value FROM GRAC_New.reference_option WHERE option_group='evidence-cadence' AND status='Active'", r =>
        {
            lk.EvidenceCadences.Add(S(r, 0));
        });
        await Read("SELECT evidence_type_id, evidence_type_code, evidence_type_name FROM GRAC_New.evidence_type_master WHERE is_active=1 ORDER BY evidence_type_code", r =>
        {
            // Code or name: the ISO loaders derive codes from names (and add
            // -GEN on a clash), so the name is the stable thing to type.
            lk.EvidenceTypeIdByCode[S(r, 1)] = L(r, 0);
            lk.EvidenceTypeIdByCode.TryAdd(S(r, 2), L(r, 0));
            lk.EvidenceTypeOptions.Add((S(r, 1), S(r, 2)));
        });
        // Event Response (086): an active leaf under an active domain, named
        // by domain name-or-code + event name-or-code.
        await Read(@"SELECT leaf.event_type_id, leaf.event_code, leaf.event_name, root.event_code, root.event_name
                     FROM GRAC_New.event_type_master leaf
                     JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
                     WHERE leaf.status = 'Active' AND root.status = 'Active'
                     ORDER BY root.display_order, leaf.display_order", r =>
        {
            var id = L(r, 0);
            foreach (var d in new[] { S(r, 3), S(r, 4) })
                foreach (var e in new[] { S(r, 1), S(r, 2) })
                    lk.EventIdByKey[EventKey(d, e)] = id;
            lk.EventOptions.Add((S(r, 4), S(r, 2)));
        });
        return lk;
    }

    private sealed class DbLookups
    {
        public long? ActiveStatusId { get; set; }

        public HashSet<string> ExistingAuthorityCodes { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> ExistingArtifactCodes { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> ExistingReleaseKeys { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> ExistingNodeKeys { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> ExistingClassificationKeysAnyStatus { get; } = new(StringComparer.OrdinalIgnoreCase);

        public Dictionary<string, long> AuthorityIdByCode { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> ArtifactIdByCode { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> ReleaseIdByKey { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> NodeIdByKey { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> ClassificationIdByKey { get; } = new(StringComparer.OrdinalIgnoreCase);

        // Statements: release-level key (counted, for the no-node case) and
        // node-level key (the identity since 061).
        public Dictionary<string, long> StatementIdByKey { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int>  ExistingStatementKeyCounts { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> StatementIdByNodeKey { get; } = new(StringComparer.OrdinalIgnoreCase);

        // Practices: active by code and by name (counted), plus every code
        // ever used (requirement_code is unique regardless of status).
        public Dictionary<string, long> ExistingRequirementCodes { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> RequirementCodesAnyStatus { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> RequirementIdByName { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int>  ExistingRequirementNameCounts { get; } = new(StringComparer.OrdinalIgnoreCase);
        // "db:<statementId>|db:<requirementId>" for every active pair.
        public HashSet<string> ExistingPracticeStatementLinks { get; } = new(StringComparer.OrdinalIgnoreCase);

        public Dictionary<string, long> ObligationIdByName { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int>  ExistingObligationNameCounts { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> ObligationTypeIdByCode { get; } = new(StringComparer.OrdinalIgnoreCase);

        // Reference data.
        public Dictionary<string, long> FrequencyIdByKey { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<long, string> FrequencyLabelById { get; } = new();
        public List<(string Value, string Label)> FrequencyOptions { get; } = new();
        public Dictionary<string, long> EvidenceTypeIdByCode { get; } = new(StringComparer.OrdinalIgnoreCase);
        public List<(string Code, string Name)> EvidenceTypeOptions { get; } = new();
        public HashSet<string> EvidenceCadences { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, long> EventIdByKey { get; } = new(StringComparer.OrdinalIgnoreCase);
        public List<(string Domain, string Event)> EventOptions { get; } = new();

        // Populated from the incoming workbook so cross-sheet references resolve.
        public HashSet<string> NewAuthorityCodes { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> NewArtifactCodes { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> NewReleaseKeys { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> NewClassificationKeys { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> NewNodeKeys { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int> NewStatementKeyCounts { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> NewStatementNodeKeys { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, string> NewStatementNodeKeyByRelKey { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, string> NewPracticeTokenByCode { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, List<string>> NewPracticeTokensByName { get; } = new(StringComparer.OrdinalIgnoreCase);
        public HashSet<string> NewPracticeStatementLinks { get; } = new(StringComparer.OrdinalIgnoreCase);
        public Dictionary<string, int> NewObligationNameCounts { get; } = new(StringComparer.OrdinalIgnoreCase);
    }
}

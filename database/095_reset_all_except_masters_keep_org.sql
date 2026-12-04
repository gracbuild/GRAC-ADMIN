/* =====================================================================
   095_reset_all_except_masters_keep_org.sql

   Deletes ALL working data in GRAC_New and grac_practice, keeping only
     * master / lookup tables (all rows)
     * organization @organization_id (default 1) and its users:
       organization, organization_employee, organization_employee_role,
       organization_role (+ role menu permissions), user_organization_map,
       organization_sso_setting
     * (optional) that organization's structure: business functions,
       departments, divisions, locations, teams, team members, metadata
     * org-scoped master tables (risk/threat/vulnerability masters, asset
       form templates, TPRM templates, feature flags ...) -- rows of
       @organization_id plus global rows (organization_id IS NULL)
     * (optional) the GRAC_New repository catalogue: artifacts, releases,
       source structure, statements, practices, obligations, mappings

   ---------------------------------------------------------------------
   DEFAULT IS A DRY RUN.  Everything runs inside one transaction, the
   report is shown, and the transaction is ROLLED BACK.  Nothing changes
   until @commit = 1.  Take a full database backup before @commit = 1.
   Run when nobody is using the application: the dry run holds locks on
   every table until it rolls back.
   ---------------------------------------------------------------------

   HOW ROWS ARE KEPT
   -----------------
   Category per table (section 1):
     M  master          keep every row
     O  org-scoped      keep organization_id = @organization_id
                        (+ organization_id IS NULL when @keep_global_rows = 1)
     S  org structure   same as O when @keep_org_structure = 1, else X
     K  catalogue       same as M when @keep_repository_catalogue = 1, else X
     C  child           keep a row only when every non-master row it points
                        to (by foreign key) is kept, e.g. role menu
                        permissions of kept roles, fields of kept templates
     X  clear           delete every row ...
   ... EXCEPT rows that a kept row points to by a foreign key.  Those are
   pulled in automatically (e.g. the team / vendor an employee points to),
   so the result always satisfies every foreign key.  The report shows
   them as kept rows in an X table.

   SAFETY CHECKS (any failure rolls everything back)
     * an unclassified table in either schema stops the run
     * an O/C table without a single integer primary key stops the run
     * if any kept row anywhere carries a different organization_id
       (pulled in through a foreign key), the run stops and lists it
     * after the delete every suspended foreign key is re-validated
       WITH CHECK -- a broken reference anywhere rolls back

   AUDIT
   -----
   Audit / log tables (audit_trace*, transaction_audit, practice_audit_trace,
   entity_state_transition_log ...) are cleared.  Their immutability
   triggers are disabled only inside the transaction and re-enabled before
   it ends.  Record this run in the change log.

   GRAC_New.cm_user (Control Management admin users) is not
   organization-scoped and is kept in full.
   ===================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @organization_id           BIGINT = 1;
DECLARE @commit                    BIT    = 0;   -- 0 = dry run (rollback), 1 = delete for real
DECLARE @keep_repository_catalogue BIT    = 1;   -- 1 = keep artifacts/releases/statements/practices/obligations
DECLARE @keep_org_structure        BIT    = 1;   -- 1 = keep org 1 departments/divisions/locations/teams ...
DECLARE @keep_global_rows          BIT    = 1;   -- 1 = keep organization_id IS NULL rows in O tables
DECLARE @reseed_empty_tables       BIT    = 0;   -- 1 = after commit, reseed identity of tables left empty

PRINT CONCAT(N'=== 095 reset | DB ', DB_NAME(), N' | org ', @organization_id, N' | ',
             CASE WHEN @commit = 1 THEN N'COMMIT' ELSE N'DRY RUN (rollback)' END, N' ===');

/* =====================================================================
   1. Classification
   ===================================================================== */
IF OBJECT_ID('tempdb..#cls')  IS NOT NULL DROP TABLE #cls;
IF OBJECT_ID('tempdb..#t')    IS NOT NULL DROP TABLE #t;
IF OBJECT_ID('tempdb..#fk')   IS NOT NULL DROP TABLE #fk;
IF OBJECT_ID('tempdb..#keep') IS NOT NULL DROP TABLE #keep;
IF OBJECT_ID('tempdb..#trg')  IS NOT NULL DROP TABLE #trg;

CREATE TABLE #cls(sch SYSNAME NOT NULL, name SYSNAME NOT NULL, cat CHAR(1) NOT NULL, PRIMARY KEY(sch, name));

INSERT #cls(sch, name, cat) VALUES
    -- GRAC_New : masters
    (N'GRAC_New', N'authority', 'M'), (N'GRAC_New', N'reference_option', 'M'), (N'GRAC_New', N'applicability_attribute', 'M'),
    (N'GRAC_New', N'control_domain', 'M'), (N'GRAC_New', N'control_sub_domain', 'M'),
    (N'GRAC_New', N'evidence_type_master', 'M'), (N'GRAC_New', N'obligation_type_master', 'M'), (N'GRAC_New', N'event_type_master', 'M'),
    (N'GRAC_New', N'time_zone_master', 'M'), (N'GRAC_New', N'sla_master', 'M'),
    (N'GRAC_New', N'cm_entity_master', 'M'), (N'GRAC_New', N'approval_workflow_config', 'M'),
    (N'GRAC_New', N'cm_user', 'M'), (N'GRAC_New', N'cm_role', 'M'), (N'GRAC_New', N'cm_user_role', 'M'),
    (N'GRAC_New', N'cm_menu', 'M'), (N'GRAC_New', N'cm_role_permission', 'M'),
    (N'GRAC_New', N'security_role', 'M'), (N'GRAC_New', N'security_permission', 'M'),
    (N'GRAC_New', N'security_role_permission', 'M'), (N'GRAC_New', N'security_user_role', 'M'),
    (N'GRAC_New', N'assurance_category', 'M'), (N'GRAC_New', N'assurance_scoring_model', 'M'),
    (N'GRAC_New', N'assurance_observation_severity', 'M'), (N'GRAC_New', N'assurance_gap_category', 'M'),
    (N'GRAC_New', N'assurance_workflow_template', 'M'), (N'GRAC_New', N'assurance_workflow_stage', 'M'),
    (N'GRAC_New', N'assurance_question_type', 'M'), (N'GRAC_New', N'assurance_sampling_model', 'M'),
    (N'GRAC_New', N'assurance_frequency_type', 'M'), (N'GRAC_New', N'assurance_report_template', 'M'),
    (N'GRAC_New', N'assurance_starter_template', 'M'), (N'GRAC_New', N'assurance_starter_template_question', 'M'),
    -- GRAC_New : organization (keep @organization_id only)
    (N'GRAC_New', N'organization', 'O'),
    -- GRAC_New : repository catalogue (kept when @keep_repository_catalogue = 1)
    (N'GRAC_New', N'artifact', 'K'), (N'GRAC_New', N'artifact_industry_map', 'K'), (N'GRAC_New', N'artifact_jurisdiction_map', 'K'),
    (N'GRAC_New', N'release', 'K'), (N'GRAC_New', N'statement_classification', 'K'), (N'GRAC_New', N'source_structure_node', 'K'),
    (N'GRAC_New', N'framework_statement', 'K'), (N'GRAC_New', N'framework_statement_classification_map', 'K'),
    (N'GRAC_New', N'control', 'K'), (N'GRAC_New', N'control_keyword', 'K'), (N'GRAC_New', N'requirement', 'K'),
    (N'GRAC_New', N'obligation', 'K'), (N'GRAC_New', N'requirement_obligation', 'K'), (N'GRAC_New', N'requirement_obligation_evidence', 'K'),
    (N'GRAC_New', N'obligation_evidence_type', 'K'), (N'GRAC_New', N'obligation_requirement_release_map', 'K'),
    (N'GRAC_New', N'obligation_framework_statement_map', 'K'),
    (N'GRAC_New', N'obligation_state_rule', 'K'), (N'GRAC_New', N'obligation_execution_spec', 'K'),
    (N'GRAC_New', N'obligation_assurance_spec', 'K'), (N'GRAC_New', N'obligation_event_response', 'K'),
    (N'GRAC_New', N'obligation_constraint_rule', 'K'), (N'GRAC_New', N'obligation_retention_spec', 'K'),
    (N'GRAC_New', N'obligation_state_evidence_link', 'K'), (N'GRAC_New', N'obligation_execution_evidence_link', 'K'),
    (N'GRAC_New', N'obligation_assurance_evidence_link', 'K'), (N'GRAC_New', N'obligation_event_response_evidence_link', 'K'),
    (N'GRAC_New', N'obligation_constraint_evidence_link', 'K'), (N'GRAC_New', N'obligation_retention_evidence_link', 'K'),
    (N'GRAC_New', N'source_control_map', 'K'), (N'GRAC_New', N'control_requirement_map', 'K'),
    (N'GRAC_New', N'framework_statement_control_map', 'K'), (N'GRAC_New', N'framework_statement_requirement_map', 'K'),
    (N'GRAC_New', N'applicability_rule', 'K'),
    -- GRAC_New : working / audit data
    (N'GRAC_New', N'change_management', 'X'), (N'GRAC_New', N'change_management_field', 'X'), (N'GRAC_New', N'change_event', 'X'),
    (N'GRAC_New', N'impact_analysis', 'X'), (N'GRAC_New', N'notification', 'X'), (N'GRAC_New', N'approval_action', 'X'),
    (N'GRAC_New', N'assurance_event_occurrence', 'X'), (N'GRAC_New', N'assurance_checklist_item', 'X'),
    (N'GRAC_New', N'assurance_checklist_evidence', 'X'), (N'GRAC_New', N'cm_cascade_deactivation', 'X'),
    (N'GRAC_New', N'audit_trace', 'X'), (N'GRAC_New', N'audit_trace_event', 'X'), (N'GRAC_New', N'audit_trace_detail', 'X'),
    (N'GRAC_New', N'transaction_audit', 'X'), (N'GRAC_New', N'assurance_metadata_version', 'X'),
    (N'GRAC_New', N'migration_086_assurance_conversion', 'X'), (N'GRAC_New', N'migration_086_assurance_mode', 'X'),
    (N'GRAC_New', N'migration_086_event_response_sla', 'X'), (N'GRAC_New', N'migration_086_evidence_link', 'X'),
    (N'GRAC_New', N'release_control_map_archive', 'X'),
    (N'GRAC_New', N'zz_056_backup_obligation_statement_map', 'X'),
    (N'GRAC_New', N'zz_068_backup_evidence_cadence', 'X'),
    -- grac_practice (generated from the table list of 2026-11-21)
    (N'grac_practice', N'applicability_status_master', 'M'),
    (N'grac_practice', N'asset_activity_template', 'M'),
    (N'grac_practice', N'asset_contract_contact_role', 'M'),
    (N'grac_practice', N'asset_escalation_matrix_default', 'M'),
    (N'grac_practice', N'asset_evidence_field', 'M'),
    (N'grac_practice', N'asset_field_data_type_master', 'M'),
    (N'grac_practice', N'asset_field_definition', 'M'),
    (N'grac_practice', N'asset_field_group_master', 'M'),
    (N'grac_practice', N'asset_field_validation_rule', 'M'),
    (N'grac_practice', N'asset_governance_kpi', 'M'),
    (N'grac_practice', N'asset_legacy_status_map', 'M'),
    (N'grac_practice', N'asset_lifecycle_status_phase', 'M'),
    (N'grac_practice', N'asset_lifecycle_transition_gate', 'M'),
    (N'grac_practice', N'asset_notification_activity', 'M'),
    (N'grac_practice', N'asset_notification_default_recipient', 'M'),
    (N'grac_practice', N'asset_notification_default_stage', 'M'),
    (N'grac_practice', N'asset_notification_recipient_type', 'M'),
    (N'grac_practice', N'asset_option_list_master', 'M'),
    (N'grac_practice', N'asset_privacy_requirement', 'M'),
    (N'grac_practice', N'asset_relationship_type', 'M'),
    (N'grac_practice', N'asset_report_definition', 'M'),
    (N'grac_practice', N'asset_workflow_definition', 'M'),
    (N'grac_practice', N'asset_workflow_step', 'M'),
    (N'grac_practice', N'assurance_activity_status_master', 'M'),
    (N'grac_practice', N'assurance_result_status_master', 'M'),
    (N'grac_practice', N'assurance_type_master', 'M'),
    (N'grac_practice', N'collection_method_master', 'M'),
    (N'grac_practice', N'connection_type_master', 'M'),
    (N'grac_practice', N'criticality_master', 'M'),
    (N'grac_practice', N'dependency_asset_category_master', 'M'),
    (N'grac_practice', N'dependency_asset_subcategory_master', 'M'),
    (N'grac_practice', N'dependency_asset_type_master', 'M'),
    (N'grac_practice', N'dependency_hosting_type_master', 'M'),
    (N'grac_practice', N'dependency_license_type_master', 'M'),
    (N'grac_practice', N'dependency_resolution_status_master', 'M'),
    (N'grac_practice', N'dependency_service_category_master', 'M'),
    (N'grac_practice', N'dependency_type_master', 'M'),
    (N'grac_practice', N'dependency_type_source_config', 'M'),
    (N'grac_practice', N'document_distribution_type_master', 'M'),
    (N'grac_practice', N'document_source_type_master', 'M'),
    (N'grac_practice', N'document_stage_master', 'M'),
    (N'grac_practice', N'document_status_master', 'M'),
    (N'grac_practice', N'document_type_master', 'M'),
    (N'grac_practice', N'entity_state_transition_rule', 'M'),
    (N'grac_practice', N'entity_status_master', 'M'),
    (N'grac_practice', N'event_profile_dimension_master', 'M'),
    (N'grac_practice', N'evidence_alignment_status_master', 'M'),
    (N'grac_practice', N'evidence_type_master', 'M'),
    (N'grac_practice', N'exception_type_master', 'M'),
    (N'grac_practice', N'feature_flag_master', 'M'),
    (N'grac_practice', N'frequency_master', 'M'),
    (N'grac_practice', N'gap_lifecycle_state_master', 'M'),
    (N'grac_practice', N'gap_lifecycle_transition_master', 'M'),
    (N'grac_practice', N'implementation_status_master', 'M'),
    (N'grac_practice', N'location_type_master', 'M'),
    (N'grac_practice', N'menu_master', 'M'),
    (N'grac_practice', N'obligation_type_field_rule', 'M'),
    (N'grac_practice', N'operationalization_status_master', 'M'),
    (N'grac_practice', N'org_assurance_approach_master', 'M'),
    (N'grac_practice', N'org_assurance_engagement_initiation_master', 'M'),
    (N'grac_practice', N'org_assurance_execution_status_master', 'M'),
    (N'grac_practice', N'org_assurance_mandate_master', 'M'),
    (N'grac_practice', N'org_assurance_observation_origin_master', 'M'),
    (N'grac_practice', N'org_assurance_observation_severity_master', 'M'),
    (N'grac_practice', N'org_assurance_observation_status_master', 'M'),
    (N'grac_practice', N'org_assurance_plan_status_master', 'M'),
    (N'grac_practice', N'org_assurance_planning_methodology_master', 'M'),
    (N'grac_practice', N'org_assurance_report_section_master', 'M'),
    (N'grac_practice', N'org_assurance_scope_dimension_master', 'M'),
    (N'grac_practice', N'org_assurance_status_master', 'M'),
    (N'grac_practice', N'org_assurance_testing_method_master', 'M'),
    (N'grac_practice', N'org_registry_master_value', 'M'),
    (N'grac_practice', N'organization_metadata_definition', 'M'),
    (N'grac_practice', N'origin_type_master', 'M'),
    (N'grac_practice', N'rbac_rule', 'M'),
    (N'grac_practice', N'record_status_master', 'M'),
    (N'grac_practice', N'reference_option', 'M'),
    (N'grac_practice', N'registry_organization', 'M'),
    (N'grac_practice', N'related_entity_type_master', 'M'),
    (N'grac_practice', N'repository_change_field_config', 'M'),
    (N'grac_practice', N'repository_copy_config', 'M'),
    (N'grac_practice', N'risk_source_master', 'M'),
    (N'grac_practice', N'role_responsibility_master', 'M'),
    (N'grac_practice', N'schedule_override_type_master', 'M'),
    (N'grac_practice', N'security_permission', 'M'),
    (N'grac_practice', N'security_role', 'M'),
    (N'grac_practice', N'security_role_permission', 'M'),
    (N'grac_practice', N'subscription_status_master', 'M'),
    (N'grac_practice', N'task_type_master', 'M'),
    (N'grac_practice', N'tprm_reference_list', 'M'),
    (N'grac_practice', N'tprm_sample_profile', 'M'),
    (N'grac_practice', N'organization', 'O'),
    (N'grac_practice', N'organization_employee', 'O'),
    (N'grac_practice', N'organization_role', 'O'),
    (N'grac_practice', N'user_organization_map', 'O'),
    (N'grac_practice', N'organization_sso_setting', 'O'),
    (N'grac_practice', N'committee_designation_master', 'O'),
    (N'grac_practice', N'entity_type_master', 'O'),
    (N'grac_practice', N'risk_category_master', 'O'),
    (N'grac_practice', N'risk_impact_area_master', 'O'),
    (N'grac_practice', N'risk_impact_master', 'O'),
    (N'grac_practice', N'risk_likelihood_master', 'O'),
    (N'grac_practice', N'risk_matrix_cell', 'O'),
    (N'grac_practice', N'risk_type_master', 'O'),
    (N'grac_practice', N'threat_master', 'O'),
    (N'grac_practice', N'vulnerability_master', 'O'),
    (N'grac_practice', N'feature_flag', 'O'),
    (N'grac_practice', N'asset_form_template', 'O'),
    (N'grac_practice', N'asset_verification_sla_rule', 'O'),
    (N'grac_practice', N'asset_verification_settings', 'O'),
    (N'grac_practice', N'asset_escalation_matrix', 'O'),
    (N'grac_practice', N'asset_notification_profile', 'O'),
    (N'grac_practice', N'asset_valuation_config', 'O'),
    (N'grac_practice', N'tprm_reference_value', 'O'),
    (N'grac_practice', N'tprm_library_item', 'O'),
    (N'grac_practice', N'tprm_template', 'O'),
    (N'grac_practice', N'tprm_review_rule', 'O'),
    (N'grac_practice', N'tprm_approval_rule', 'O'),
    (N'grac_practice', N'org_assurance_universe_master', 'O'),
    (N'grac_practice', N'event_definition', 'O'),
    (N'grac_practice', N'workflow', 'O'),
    (N'grac_practice', N'risk_methodology_version', 'O'),
    (N'grac_practice', N'organization_business_function', 'S'),
    (N'grac_practice', N'organization_department', 'S'),
    (N'grac_practice', N'organization_division', 'S'),
    (N'grac_practice', N'organization_location', 'S'),
    (N'grac_practice', N'organization_team', 'S'),
    (N'grac_practice', N'organization_team_member', 'S'),
    (N'grac_practice', N'organization_metadata_value', 'S'),
    (N'grac_practice', N'organization_role_responsibility', 'S'),
    (N'grac_practice', N'organization_employee_role', 'C'),
    (N'grac_practice', N'organization_role_menu_permission', 'C'),
    (N'grac_practice', N'asset_form_template_section', 'C'),
    (N'grac_practice', N'asset_form_template_field', 'C'),
    (N'grac_practice', N'asset_form_template_rule', 'C'),
    (N'grac_practice', N'asset_form_template_rule_condition', 'C'),
    (N'grac_practice', N'asset_notification_stage', 'C'),
    (N'grac_practice', N'asset_notification_stage_recipient', 'C'),
    (N'grac_practice', N'asset_cia_scale_level', 'C'),
    (N'grac_practice', N'asset_criticality_level', 'C'),
    (N'grac_practice', N'asset_value_band', 'C'),
    (N'grac_practice', N'tprm_template_version', 'C'),
    (N'grac_practice', N'tprm_q_section', 'C'),
    (N'grac_practice', N'tprm_q_question', 'C'),
    (N'grac_practice', N'tprm_q_option', 'C'),
    (N'grac_practice', N'tprm_rm_band', 'C'),
    (N'grac_practice', N'tprm_rm_dimension', 'C'),
    (N'grac_practice', N'tprm_rm_factor', 'C'),
    (N'grac_practice', N'tprm_rm_factor_option', 'C'),
    (N'grac_practice', N'tprm_rm_tier_rule', 'C'),
    (N'grac_practice', N'risk_methodology_appetite', 'C'),
    (N'grac_practice', N'risk_methodology_dimension', 'C'),
    (N'grac_practice', N'risk_methodology_dimension_level', 'C'),
    (N'grac_practice', N'risk_methodology_impact_area', 'C'),
    (N'grac_practice', N'risk_methodology_matrix_cell', 'C'),
    (N'grac_practice', N'risk_methodology_score_band', 'C'),
    (N'grac_practice', N'workflow_stage', 'C'),
    (N'grac_practice', N'asset_activity_campaign', 'X'),
    (N'grac_practice', N'asset_activity_disposition', 'X'),
    (N'grac_practice', N'asset_activity_occurrence', 'X'),
    (N'grac_practice', N'asset_activity_result', 'X'),
    (N'grac_practice', N'asset_activity_schedule', 'X'),
    (N'grac_practice', N'asset_activity_setting', 'X'),
    (N'grac_practice', N'asset_alias', 'X'),
    (N'grac_practice', N'asset_assignment_history', 'X'),
    (N'grac_practice', N'asset_attestation', 'X'),
    (N'grac_practice', N'asset_attestation_campaign', 'X'),
    (N'grac_practice', N'asset_attestation_profile', 'X'),
    (N'grac_practice', N'asset_attestation_state', 'X'),
    (N'grac_practice', N'asset_attribute_source', 'X'),
    (N'grac_practice', N'asset_consistency_finding', 'X'),
    (N'grac_practice', N'asset_consistency_rule', 'X'),
    (N'grac_practice', N'asset_consistency_rule_condition', 'X'),
    (N'grac_practice', N'asset_contract', 'X'),
    (N'grac_practice', N'asset_contract_contact', 'X'),
    (N'grac_practice', N'asset_contract_coverage', 'X'),
    (N'grac_practice', N'asset_contract_document', 'X'),
    (N'grac_practice', N'asset_contract_entitlement', 'X'),
    (N'grac_practice', N'asset_contract_renewal', 'X'),
    (N'grac_practice', N'asset_contract_renewal_item', 'X'),
    (N'grac_practice', N'asset_contract_version', 'X'),
    (N'grac_practice', N'asset_contract_version_contact', 'X'),
    (N'grac_practice', N'asset_coverage_requirement', 'X'),
    (N'grac_practice', N'asset_coverage_settings', 'X'),
    (N'grac_practice', N'asset_discovery_batch', 'X'),
    (N'grac_practice', N'asset_discovery_link', 'X'),
    (N'grac_practice', N'asset_discovery_observation', 'X'),
    (N'grac_practice', N'asset_discovery_priority', 'X'),
    (N'grac_practice', N'asset_discovery_setting', 'X'),
    (N'grac_practice', N'asset_discovery_source', 'X'),
    (N'grac_practice', N'asset_duplicate_decision', 'X'),
    (N'grac_practice', N'asset_field_option_org', 'X'),
    (N'grac_practice', N'asset_field_value', 'X'),
    (N'grac_practice', N'asset_firmware_compatibility', 'X'),
    (N'grac_practice', N'asset_firmware_installation', 'X'),
    (N'grac_practice', N'asset_firmware_product', 'X'),
    (N'grac_practice', N'asset_firmware_release', 'X'),
    (N'grac_practice', N'asset_governance_org_setting', 'X'),
    (N'grac_practice', N'asset_governance_relationship_rule', 'X'),
    (N'grac_practice', N'asset_governance_setting', 'X'),
    (N'grac_practice', N'asset_governance_snapshot', 'X'),
    (N'grac_practice', N'asset_governance_snapshot_item', 'X'),
    (N'grac_practice', N'asset_governance_snapshot_kpi', 'X'),
    (N'grac_practice', N'asset_identification_rule', 'X'),
    (N'grac_practice', N'asset_lifecycle_change', 'X'),
    (N'grac_practice', N'asset_make', 'X'),
    (N'grac_practice', N'asset_make_asset_type', 'X'),
    (N'grac_practice', N'asset_merge_split_approval', 'X'),
    (N'grac_practice', N'asset_merge_split_event', 'X'),
    (N'grac_practice', N'asset_merge_split_member', 'X'),
    (N'grac_practice', N'asset_merge_split_object', 'X'),
    (N'grac_practice', N'asset_model', 'X'),
    (N'grac_practice', N'asset_notification_occurrence', 'X'),
    (N'grac_practice', N'asset_notification_outbox', 'X'),
    (N'grac_practice', N'asset_os_compatibility', 'X'),
    (N'grac_practice', N'asset_os_installation', 'X'),
    (N'grac_practice', N'asset_os_product', 'X'),
    (N'grac_practice', N'asset_os_release', 'X'),
    (N'grac_practice', N'asset_privacy_exception', 'X'),
    (N'grac_practice', N'asset_privacy_review', 'X'),
    (N'grac_practice', N'asset_privacy_setting', 'X'),
    (N'grac_practice', N'asset_reconciliation_exception', 'X'),
    (N'grac_practice', N'asset_relationship', 'X'),
    (N'grac_practice', N'asset_relationship_history', 'X'),
    (N'grac_practice', N'asset_report_delivery', 'X'),
    (N'grac_practice', N'asset_report_delivery_recipient', 'X'),
    (N'grac_practice', N'asset_report_export', 'X'),
    (N'grac_practice', N'asset_report_org_setting', 'X'),
    (N'grac_practice', N'asset_report_schedule', 'X'),
    (N'grac_practice', N'asset_report_schedule_recipient', 'X'),
    (N'grac_practice', N'asset_restrictive_review', 'X'),
    (N'grac_practice', N'asset_scheduler_run', 'X'),
    (N'grac_practice', N'asset_split_allocation', 'X'),
    (N'grac_practice', N'asset_stale_review', 'X'),
    (N'grac_practice', N'asset_stale_setting', 'X'),
    (N'grac_practice', N'asset_technology_exception', 'X'),
    (N'grac_practice', N'asset_type_org_default', 'X'),
    (N'grac_practice', N'asset_valuation_history', 'X'),
    (N'grac_practice', N'asset_valuation_recalc_run', 'X'),
    (N'grac_practice', N'asset_valuation_result', 'X'),
    (N'grac_practice', N'asset_verification_exception', 'X'),
    (N'grac_practice', N'asset_workflow_case', 'X'),
    (N'grac_practice', N'asset_workflow_case_step', 'X'),
    (N'grac_practice', N'assurance_activity', 'X'),
    (N'grac_practice', N'assurance_calendar_config', 'X'),
    (N'grac_practice', N'assurance_dependency_check', 'X'),
    (N'grac_practice', N'assurance_evidence_check', 'X'),
    (N'grac_practice', N'assurance_execution', 'X'),
    (N'grac_practice', N'assurance_finding', 'X'),
    (N'grac_practice', N'assurance_result', 'X'),
    (N'grac_practice', N'assurance_schedule_override', 'X'),
    (N'grac_practice', N'assurance_schedule_rule', 'X'),
    (N'grac_practice', N'assurance_signal', 'X'),
    (N'grac_practice', N'business_service', 'X'),
    (N'grac_practice', N'business_service_consumer', 'X'),
    (N'grac_practice', N'business_service_history', 'X'),
    (N'grac_practice', N'business_service_setting', 'X'),
    (N'grac_practice', N'checklist', 'X'),
    (N'grac_practice', N'checklist_item', 'X'),
    (N'grac_practice', N'custom_gap', 'X'),
    (N'grac_practice', N'custom_gap_action', 'X'),
    (N'grac_practice', N'custom_gap_analysis', 'X'),
    (N'grac_practice', N'custom_gap_downstream_link', 'X'),
    (N'grac_practice', N'custom_gap_history', 'X'),
    (N'grac_practice', N'custom_gap_observation', 'X'),
    (N'grac_practice', N'custom_gap_practice_map', 'X'),
    (N'grac_practice', N'custom_release_source_structure', 'X'),
    (N'grac_practice', N'custom_release_statement', 'X'),
    (N'grac_practice', N'custom_statement_classification', 'X'),
    (N'grac_practice', N'dependency_custodian_mapping', 'X'),
    (N'grac_practice', N'document_acknowledgement', 'X'),
    (N'grac_practice', N'document_acknowledgement_document', 'X'),
    (N'grac_practice', N'document_acknowledgement_pending', 'X'),
    (N'grac_practice', N'document_acknowledgement_user', 'X'),
    (N'grac_practice', N'document_upload', 'X'),
    (N'grac_practice', N'document_upload_distribution_department', 'X'),
    (N'grac_practice', N'document_upload_distribution_employee', 'X'),
    (N'grac_practice', N'document_upload_file', 'X'),
    (N'grac_practice', N'document_upload_history', 'X'),
    (N'grac_practice', N'entity_state_transition_log', 'X'),
    (N'grac_practice', N'event_audit', 'X'),
    (N'grac_practice', N'event_autoraise_queue', 'X'),
    (N'grac_practice', N'event_checklist_mapping', 'X'),
    (N'grac_practice', N'event_gap', 'X'),
    (N'grac_practice', N'event_instance', 'X'),
    (N'grac_practice', N'event_instance_item', 'X'),
    (N'grac_practice', N'event_instance_obligation', 'X'),
    (N'grac_practice', N'event_mapping_resolution', 'X'),
    (N'grac_practice', N'event_obligation_applicability', 'X'),
    (N'grac_practice', N'event_profile', 'X'),
    (N'grac_practice', N'event_profile_criteria', 'X'),
    (N'grac_practice', N'event_profile_criteria_value', 'X'),
    (N'grac_practice', N'evidence_automation_binding', 'X'),
    (N'grac_practice', N'evidence_automation_event', 'X'),
    (N'grac_practice', N'evidence_automation_notice', 'X'),
    (N'grac_practice', N'evidence_expiry_notice', 'X'),
    (N'grac_practice', N'evidence_item', 'X'),
    (N'grac_practice', N'evidence_item_file', 'X'),
    (N'grac_practice', N'evidence_link', 'X'),
    (N'grac_practice', N'exception_request', 'X'),
    (N'grac_practice', N'exception_request_attachment', 'X'),
    (N'grac_practice', N'exception_request_history', 'X'),
    (N'grac_practice', N'exception_request_practice', 'X'),
    (N'grac_practice', N'exception_request_task', 'X'),
    (N'grac_practice', N'org_assurance_definition', 'X'),
    (N'grac_practice', N'org_assurance_definition_framework', 'X'),
    (N'grac_practice', N'org_assurance_definition_history', 'X'),
    (N'grac_practice', N'org_assurance_definition_mandate', 'X'),
    (N'grac_practice', N'org_assurance_definition_mapping', 'X'),
    (N'grac_practice', N'org_assurance_definition_question_set', 'X'),
    (N'grac_practice', N'org_assurance_definition_version', 'X'),
    (N'grac_practice', N'org_assurance_engagement_definition', 'X'),
    (N'grac_practice', N'org_assurance_engagement_team', 'X'),
    (N'grac_practice', N'org_assurance_evidence_config', 'X'),
    (N'grac_practice', N'org_assurance_execution', 'X'),
    (N'grac_practice', N'org_assurance_execution_activity', 'X'),
    (N'grac_practice', N'org_assurance_execution_entity', 'X'),
    (N'grac_practice', N'org_assurance_execution_question', 'X'),
    (N'grac_practice', N'org_assurance_execution_response', 'X'),
    (N'grac_practice', N'org_assurance_execution_scope_exclusion', 'X'),
    (N'grac_practice', N'org_assurance_execution_scope_review', 'X'),
    (N'grac_practice', N'org_assurance_execution_scope_review_category', 'X'),
    (N'grac_practice', N'org_assurance_execution_scope_review_item', 'X'),
    (N'grac_practice', N'org_assurance_observation', 'X'),
    (N'grac_practice', N'org_assurance_observation_evidence', 'X'),
    (N'grac_practice', N'org_assurance_observation_history', 'X'),
    (N'grac_practice', N'org_assurance_plan', 'X'),
    (N'grac_practice', N'org_assurance_plan_item', 'X'),
    (N'grac_practice', N'org_assurance_plan_programme', 'X'),
    (N'grac_practice', N'org_assurance_plan_rec_setting', 'X'),
    (N'grac_practice', N'org_assurance_plan_recommendation', 'X'),
    (N'grac_practice', N'org_assurance_plan_recommendation_history', 'X'),
    (N'grac_practice', N'org_assurance_plan_revision', 'X'),
    (N'grac_practice', N'org_assurance_question', 'X'),
    (N'grac_practice', N'org_assurance_question_link', 'X'),
    (N'grac_practice', N'org_assurance_question_set', 'X'),
    (N'grac_practice', N'org_assurance_rbia_assessment', 'X'),
    (N'grac_practice', N'org_assurance_rbia_band', 'X'),
    (N'grac_practice', N'org_assurance_rbia_history', 'X'),
    (N'grac_practice', N'org_assurance_rbia_level', 'X'),
    (N'grac_practice', N'org_assurance_rbia_methodology', 'X'),
    (N'grac_practice', N'org_assurance_rbia_parameter', 'X'),
    (N'grac_practice', N'org_assurance_rbia_question', 'X'),
    (N'grac_practice', N'org_assurance_rbia_question_option', 'X'),
    (N'grac_practice', N'org_assurance_rbia_response', 'X'),
    (N'grac_practice', N'org_assurance_rbia_score', 'X'),
    (N'grac_practice', N'org_assurance_report', 'X'),
    (N'grac_practice', N'org_assurance_report_history', 'X'),
    (N'grac_practice', N'org_assurance_report_issue', 'X'),
    (N'grac_practice', N'org_assurance_report_section', 'X'),
    (N'grac_practice', N'org_assurance_report_template', 'X'),
    (N'grac_practice', N'org_assurance_report_template_section', 'X'),
    (N'grac_practice', N'org_assurance_scope_category', 'X'),
    (N'grac_practice', N'org_assurance_scope_condition', 'X'),
    (N'grac_practice', N'org_assurance_scope_condition_value', 'X'),
    (N'grac_practice', N'org_assurance_scope_group', 'X'),
    (N'grac_practice', N'org_assurance_scope_resolution', 'X'),
    (N'grac_practice', N'org_assurance_scope_resolution_entity', 'X'),
    (N'grac_practice', N'org_assurance_scoring_band', 'X'),
    (N'grac_practice', N'org_assurance_scoring_config', 'X'),
    (N'grac_practice', N'org_assurance_trigger_config', 'X'),
    (N'grac_practice', N'org_assurance_universe_exclusion', 'X'),
    (N'grac_practice', N'org_assurance_universe_history', 'X'),
    (N'grac_practice', N'org_assurance_universe_mapping', 'X'),
    (N'grac_practice', N'org_assurance_universe_relationship', 'X'),
    (N'grac_practice', N'org_assurance_universe_source', 'X'),
    (N'grac_practice', N'org_assurance_universe_subject', 'X'),
    (N'grac_practice', N'org_assurance_workflow_config', 'X'),
    (N'grac_practice', N'org_assurance_workflow_stage', 'X'),
    (N'grac_practice', N'org_assurance_working_paper', 'X'),
    (N'grac_practice', N'org_risk_acceptance_authority', 'X'),
    (N'grac_practice', N'org_risk_acceptance_authority_history', 'X'),
    (N'grac_practice', N'org_risk_config', 'X'),
    (N'grac_practice', N'org_risk_config_notify_role', 'X'),
    (N'grac_practice', N'org_sla_config', 'X'),
    (N'grac_practice', N'org_sla_config_notify_role', 'X'),
    (N'grac_practice', N'org_task_default_owner', 'X'),
    (N'grac_practice', N'organization_channel_process', 'X'),
    (N'grac_practice', N'organization_channel_product', 'X'),
    (N'grac_practice', N'organization_committee', 'X'),
    (N'grac_practice', N'organization_committee_member', 'X'),
    (N'grac_practice', N'organization_control', 'X'),
    (N'grac_practice', N'organization_control_requirement', 'X'),
    (N'grac_practice', N'organization_control_requirement_map', 'X'),
    (N'grac_practice', N'organization_delivery_channel', 'X'),
    (N'grac_practice', N'organization_dependency_application', 'X'),
    (N'grac_practice', N'organization_dependency_asset', 'X'),
    (N'grac_practice', N'organization_dependency_process', 'X'),
    (N'grac_practice', N'organization_dependency_tool', 'X'),
    (N'grac_practice', N'organization_dependency_vendor', 'X'),
    (N'grac_practice', N'organization_framework_statements', 'X'),
    (N'grac_practice', N'organization_obligation', 'X'),
    (N'grac_practice', N'organization_obligation_evidence', 'X'),
    (N'grac_practice', N'organization_obligation_requirement_map', 'X'),
    (N'grac_practice', N'organization_process_risk_category', 'X'),
    (N'grac_practice', N'organization_product_service', 'X'),
    (N'grac_practice', N'organization_repository_change', 'X'),
    (N'grac_practice', N'organization_repository_change_notification', 'X'),
    (N'grac_practice', N'organization_repository_control', 'X'),
    (N'grac_practice', N'organization_repository_requirement', 'X'),
    (N'grac_practice', N'organization_requirement', 'X'),
    (N'grac_practice', N'organization_source_control_map', 'X'),
    (N'grac_practice', N'organization_statement_applicability', 'X'),
    (N'grac_practice', N'organization_statement_practice_mapping', 'X'),
    (N'grac_practice', N'organization_statement_requirement_map', 'X'),
    (N'grac_practice', N'organization_statement_structure_node', 'X'),
    (N'grac_practice', N'password_reset_token', 'X'),
    (N'grac_practice', N'practice', 'X'),
    (N'grac_practice', N'practice_audit_trace', 'X'),
    (N'grac_practice', N'practice_dependency_resolution', 'X'),
    (N'grac_practice', N'practice_gap', 'X'),
    (N'grac_practice', N'practice_gap_obligation', 'X'),
    (N'grac_practice', N'practice_instance', 'X'),
    (N'grac_practice', N'practice_instance_dependency', 'X'),
    (N'grac_practice', N'practice_instance_evidence', 'X'),
    (N'grac_practice', N'practice_instance_evidence_alignment', 'X'),
    (N'grac_practice', N'practice_instance_evidence_attachment', 'X'),
    (N'grac_practice', N'practice_instance_obligation', 'X'),
    (N'grac_practice', N'practice_instance_status_history', 'X'),
    (N'grac_practice', N'practice_obligation', 'X'),
    (N'grac_practice', N'practice_operationalization', 'X'),
    (N'grac_practice', N'practice_task', 'X'),
    (N'grac_practice', N'practice_task_evidence_response', 'X'),
    (N'grac_practice', N'repository_subscription', 'X'),
    (N'grac_practice', N'repository_subscription_request', 'X'),
    (N'grac_practice', N'requirement_control_correction_log', 'X'),
    (N'grac_practice', N'risk_analysis', 'X'),
    (N'grac_practice', N'risk_analysis_risk_category', 'X'),
    (N'grac_practice', N'risk_analysis_risk_type', 'X'),
    (N'grac_practice', N'risk_analysis_threat', 'X'),
    (N'grac_practice', N'risk_analysis_vulnerability', 'X'),
    (N'grac_practice', N'risk_assessment_dimension_value', 'X'),
    (N'grac_practice', N'risk_assessment_methodology', 'X'),
    (N'grac_practice', N'risk_candidate', 'X'),
    (N'grac_practice', N'risk_candidate_attachment', 'X'),
    (N'grac_practice', N'risk_candidate_history', 'X'),
    (N'grac_practice', N'risk_dependency_map', 'X'),
    (N'grac_practice', N'risk_dependency_map_source', 'X'),
    (N'grac_practice', N'risk_dependency_obligation', 'X'),
    (N'grac_practice', N'risk_impact_detail', 'X'),
    (N'grac_practice', N'risk_notification_outbox', 'X'),
    (N'grac_practice', N'risk_practice_map', 'X'),
    (N'grac_practice', N'risk_register', 'X'),
    (N'grac_practice', N'risk_register_history', 'X'),
    (N'grac_practice', N'risk_register_risk_category', 'X'),
    (N'grac_practice', N'risk_register_risk_type', 'X'),
    (N'grac_practice', N'risk_register_threat', 'X'),
    (N'grac_practice', N'risk_register_vulnerability', 'X'),
    (N'grac_practice', N'risk_residual_analysis', 'X'),
    (N'grac_practice', N'risk_treatment_task_link', 'X'),
    (N'grac_practice', N'schedule_occurrence_task', 'X'),
    (N'grac_practice', N'subscription_recommendation_history', 'X'),
    (N'grac_practice', N'task_activity', 'X'),
    (N'grac_practice', N'task_attachment', 'X'),
    (N'grac_practice', N'task_candidate', 'X'),
    (N'grac_practice', N'task_candidate_history', 'X'),
    (N'grac_practice', N'task_notification_outbox', 'X'),
    (N'grac_practice', N'task_source_action_state', 'X'),
    (N'grac_practice', N'technology_lifecycle_event', 'X'),
    (N'grac_practice', N'tprm_approval_delegation', 'X'),
    (N'grac_practice', N'tprm_custom_field', 'X'),
    (N'grac_practice', N'tprm_custom_field_value', 'X'),
    (N'grac_practice', N'tprm_dd_assessment', 'X'),
    (N'grac_practice', N'tprm_dd_questionnaire', 'X'),
    (N'grac_practice', N'tprm_dd_response', 'X'),
    (N'grac_practice', N'tprm_decision', 'X'),
    (N'grac_practice', N'tprm_decision_approval', 'X'),
    (N'grac_practice', N'tprm_engagement', 'X'),
    (N'grac_practice', N'tprm_engagement_deviation', 'X'),
    (N'grac_practice', N'tprm_engagement_history', 'X'),
    (N'grac_practice', N'tprm_engagement_link', 'X'),
    (N'grac_practice', N'tprm_engagement_scope', 'X'),
    (N'grac_practice', N'tprm_evidence_link', 'X'),
    (N'grac_practice', N'tprm_exposure_snapshot', 'X'),
    (N'grac_practice', N'tprm_finding', 'X'),
    (N'grac_practice', N'tprm_onboarding_item', 'X'),
    (N'grac_practice', N'tprm_review', 'X'),
    (N'grac_practice', N'tprm_risk_assessment', 'X'),
    (N'grac_practice', N'tprm_risk_assessment_answer', 'X'),
    (N'grac_practice', N'tprm_risk_assessment_dimension', 'X'),
    (N'grac_practice', N'tprm_safeguard_assessment', 'X'),
    (N'grac_practice', N'tprm_third_party', 'X'),
    (N'grac_practice', N'tprm_third_party_category', 'X'),
    (N'grac_practice', N'tprm_third_party_contact', 'X'),
    (N'grac_practice', N'tprm_third_party_status_history', 'X'),
    (N'grac_practice', N'tprm_vendor_match_review', 'X')
;

UPDATE #cls SET cat = CASE WHEN @keep_org_structure = 1 THEN 'O' ELSE 'X' END WHERE cat = 'S';
UPDATE #cls SET cat = CASE WHEN @keep_repository_catalogue = 1 THEN 'M' ELSE 'X' END WHERE cat = 'K';

CREATE TABLE #t(
    oid          INT           NOT NULL PRIMARY KEY,
    sch          SYSNAME       NOT NULL,
    name         SYSNAME       NOT NULL,
    full_name    NVARCHAR(300) NOT NULL,
    cat          CHAR(1)       NOT NULL,
    pk_col       SYSNAME       NULL,
    has_org_col  BIT           NOT NULL DEFAULT 0,
    has_identity BIT           NOT NULL DEFAULT 0,
    rows_before  BIGINT        NULL,
    rows_kept    BIGINT        NULL,
    rows_after   BIGINT        NULL);

INSERT #t(oid, sch, name, full_name, cat, has_org_col, has_identity)
SELECT t.object_id, s.name, t.name, QUOTENAME(s.name) + N'.' + QUOTENAME(t.name),
       ISNULL(c.cat, 'U'),
       CASE WHEN COL_LENGTH(QUOTENAME(s.name) + N'.' + QUOTENAME(t.name), N'organization_id') IS NULL THEN 0 ELSE 1 END,
       CASE WHEN EXISTS(SELECT 1 FROM sys.identity_columns ic WHERE ic.object_id = t.object_id) THEN 1 ELSE 0 END
FROM sys.tables t
JOIN sys.schemas s ON s.schema_id = t.schema_id
LEFT JOIN #cls c ON c.sch = s.name AND c.name = t.name
WHERE s.name IN (N'GRAC_New', N'grac_practice') AND t.is_ms_shipped = 0;

-- migration backup / archive tables that are not listed above are cleared
UPDATE #t SET cat = 'X'
WHERE cat = 'U' AND (name LIKE N'zz[_]%' OR name LIKE N'%[_]archive' OR name LIKE N'%[_]backup%' OR name LIKE N'migration[_]%');

-- single-column integer primary key
UPDATE t SET pk_col = x.col
FROM #t t
CROSS APPLY (SELECT col = MIN(c.name), n = COUNT(*), ty = MIN(ty.name)
             FROM sys.indexes i
             JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
             JOIN sys.columns c        ON c.object_id = ic.object_id AND c.column_id = ic.column_id
             JOIN sys.types ty         ON ty.user_type_id = c.user_type_id
             WHERE i.object_id = t.oid AND i.is_primary_key = 1) x
WHERE x.n = 1 AND x.ty IN (N'int', N'bigint', N'smallint', N'tinyint');

/* ---- pre-flight -------------------------------------------------- */
SELECT N'CLASSIFIED_TABLE_NOT_IN_DB (info)' AS Notice, c.sch, c.name
FROM #cls c WHERE NOT EXISTS (SELECT 1 FROM #t t WHERE t.sch = c.sch AND t.name = c.name);

IF EXISTS (SELECT 1 FROM #t WHERE cat = 'U')
BEGIN
    SELECT N'UNCLASSIFIED_TABLE' AS Problem, sch, name FROM #t WHERE cat = 'U' ORDER BY sch, name;
    THROW 59501, 'Tables exist that section 1 does not classify. Add each to #cls as M, O, C or X and rerun.', 1;
END;

IF EXISTS (SELECT 1 FROM #t WHERE cat IN ('O','C') AND pk_col IS NULL)
   OR EXISTS (SELECT 1 FROM #t WHERE cat = 'O' AND has_org_col = 0)
BEGIN
    SELECT N'O/C TABLE NEEDS SINGLE INT PK (and O needs organization_id)' AS Problem, sch, name, cat, pk_col, has_org_col
    FROM #t WHERE (cat IN ('O','C') AND pk_col IS NULL) OR (cat = 'O' AND has_org_col = 0);
    THROW 59502, 'An O/C table cannot be tracked row by row. Reclassify it in section 1.', 1;
END;

IF NOT EXISTS (SELECT 1 FROM grac_practice.organization WHERE organization_id = @organization_id)
    THROW 59503, 'The organization to keep does not exist in grac_practice.organization.', 1;

-- foreign keys touching either schema
CREATE TABLE #fk(
    fk_oid      INT     NOT NULL PRIMARY KEY,
    fk_name     SYSNAME NOT NULL,
    child_oid   INT     NOT NULL,
    child_full  NVARCHAR(300) NOT NULL,
    parent_oid  INT     NOT NULL,
    ncols       INT     NOT NULL,
    child_col   SYSNAME NULL,
    parent_col  SYSNAME NULL,
    was_disabled BIT    NOT NULL,
    was_untrusted BIT   NOT NULL);

INSERT #fk
SELECT fk.object_id, fk.name, fk.parent_object_id,
       QUOTENAME(OBJECT_SCHEMA_NAME(fk.parent_object_id)) + N'.' + QUOTENAME(OBJECT_NAME(fk.parent_object_id)),
       fk.referenced_object_id,
       (SELECT COUNT(*) FROM sys.foreign_key_columns x WHERE x.constraint_object_id = fk.object_id),
       (SELECT MIN(COL_NAME(x.parent_object_id, x.parent_column_id)) FROM sys.foreign_key_columns x WHERE x.constraint_object_id = fk.object_id),
       (SELECT MIN(COL_NAME(x.referenced_object_id, x.referenced_column_id)) FROM sys.foreign_key_columns x WHERE x.constraint_object_id = fk.object_id),
       fk.is_disabled, fk.is_not_trusted
FROM sys.foreign_keys fk
WHERE fk.parent_object_id IN (SELECT oid FROM #t) OR fk.referenced_object_id IN (SELECT oid FROM #t);

IF EXISTS (SELECT 1 FROM #fk f JOIN #t p ON p.oid = f.parent_oid WHERE f.ncols > 1 AND p.cat <> 'M')
BEGIN
    SELECT N'MULTI_COLUMN_FK_TO_NON_MASTER' AS Problem, f.fk_name, f.child_full, OBJECT_NAME(f.parent_oid) AS parent
    FROM #fk f JOIN #t p ON p.oid = f.parent_oid WHERE f.ncols > 1 AND p.cat <> 'M';
    THROW 59504, 'Multi-column foreign keys into non-master tables are not supported by this script.', 1;
END;

/* ---- row counts before ------------------------------------------- */
DECLARE @sql NVARCHAR(MAX), @n BIGINT, @round INT, @added BIGINT;
DECLARE @oid INT, @full NVARCHAR(300), @pk SYSNAME, @cond NVARCHAR(MAX);
DECLARE @c_oid INT, @c_full NVARCHAR(300), @c_pk SYSNAME, @c_cat CHAR(1), @c_col SYSNAME,
        @p_oid INT, @p_full NVARCHAR(300), @p_pk SYSNAME, @p_col SYSNAME;

SELECT @sql = STRING_AGG(CAST(N'UPDATE #t SET rows_before = (SELECT COUNT_BIG(1) FROM ' + full_name
                              + N') WHERE oid = ' + CAST(oid AS NVARCHAR(20)) + N';' AS NVARCHAR(MAX)), NCHAR(10))
FROM #t;
EXEC sp_executesql @sql;

CREATE TABLE #keep(oid INT NOT NULL, k BIGINT NOT NULL, PRIMARY KEY(oid, k));
CREATE TABLE #trg(trigger_name NVARCHAR(300) NOT NULL, table_full NVARCHAR(300) NOT NULL);

DECLARE @rep TABLE(sch SYSNAME, name SYSNAME, cat CHAR(1), rows_before BIGINT, rows_kept BIGINT, rows_deleted BIGINT, rows_after BIGINT);
DECLARE @problem TABLE(problem NVARCHAR(200), table_name NVARCHAR(300), detail NVARCHAR(400));

BEGIN TRY
BEGIN TRANSACTION;

/* =====================================================================
   2. Seed: O tables -> rows of @organization_id (+ global rows)
   ===================================================================== */
DECLARE cur CURSOR LOCAL FAST_FORWARD FOR SELECT oid, full_name, pk_col FROM #t WHERE cat = 'O';
OPEN cur; FETCH cur INTO @oid, @full, @pk;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'INSERT #keep(oid, k) SELECT ' + CAST(@oid AS NVARCHAR(20)) + N', ' + QUOTENAME(@pk) + N' FROM ' + @full
             + N' WHERE organization_id = @org' + CASE WHEN @keep_global_rows = 1 THEN N' OR organization_id IS NULL' ELSE N'' END + N';';
    EXEC sp_executesql @sql, N'@org BIGINT', @org = @organization_id;
    FETCH cur INTO @oid, @full, @pk;
END
CLOSE cur; DEALLOCATE cur;

/* =====================================================================
   3. Iterate until nothing new is kept:
      a. C tables: keep rows whose every non-master parent row is kept
      b. closure : keep every row that a kept row points to
   ===================================================================== */
SET @round = 0;
WHILE 1 = 1
BEGIN
    SET @round += 1; SET @added = 0;
    IF @round > 50 THROW 59505, 'Keep-set did not converge after 50 rounds.', 1;

    -- 3a
    DECLARE ccur CURSOR LOCAL FAST_FORWARD FOR SELECT oid, full_name, pk_col FROM #t WHERE cat = 'C';
    OPEN ccur; FETCH ccur INTO @oid, @full, @pk;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @cond = NULL;
        SELECT @cond = STRING_AGG(CAST(
                 N'(c.' + QUOTENAME(f.child_col) + N' IS NULL'
               + CASE WHEN p.pk_col IS NULL THEN N')'
                      ELSE N' OR EXISTS (SELECT 1 FROM ' + p.full_name + N' p JOIN #keep kp ON kp.oid = ' + CAST(p.oid AS NVARCHAR(20))
                         + N' AND kp.k = p.' + QUOTENAME(p.pk_col) + N' WHERE p.' + QUOTENAME(f.parent_col) + N' = c.' + QUOTENAME(f.child_col) + N'))' END
               AS NVARCHAR(MAX)), N' AND ')
        FROM #fk f JOIN #t p ON p.oid = f.parent_oid
        WHERE f.child_oid = @oid AND p.cat <> 'M';

        SET @sql = N'INSERT #keep(oid, k) SELECT ' + CAST(@oid AS NVARCHAR(20)) + N', c.' + QUOTENAME(@pk) + N' FROM ' + @full + N' c'
                 + N' WHERE ' + ISNULL(@cond, N'1 = 1')
                 + N' AND NOT EXISTS (SELECT 1 FROM #keep k WHERE k.oid = ' + CAST(@oid AS NVARCHAR(20)) + N' AND k.k = c.' + QUOTENAME(@pk) + N');'
                 + N' SET @n = @@ROWCOUNT;';
        EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
        SET @added += @n;
        FETCH ccur INTO @oid, @full, @pk;
    END
    CLOSE ccur; DEALLOCATE ccur;

    -- 3b
    DECLARE fcur CURSOR LOCAL FAST_FORWARD FOR
        SELECT c.oid, c.full_name, c.pk_col, c.cat, f.child_col, p.oid, p.full_name, p.pk_col, f.parent_col
        FROM #fk f
        JOIN #t c ON c.oid = f.child_oid
        JOIN #t p ON p.oid = f.parent_oid
        WHERE p.cat <> 'M' AND f.ncols = 1
          AND (c.cat = 'M' OR c.pk_col IS NOT NULL);
    OPEN fcur; FETCH fcur INTO @c_oid, @c_full, @c_pk, @c_cat, @c_col, @p_oid, @p_full, @p_pk, @p_col;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @cond = N'SELECT 1 FROM ' + @c_full + N' c'
                  + CASE WHEN @c_cat = 'M' THEN N''
                         ELSE N' JOIN #keep kc ON kc.oid = ' + CAST(@c_oid AS NVARCHAR(20)) + N' AND kc.k = c.' + QUOTENAME(@c_pk) END
                  + N' WHERE c.' + QUOTENAME(@c_col) + N' = p.' + QUOTENAME(@p_col);
        IF @p_pk IS NULL
        BEGIN
            SET @sql = N'SELECT @n = COUNT_BIG(1) FROM ' + @p_full + N' p WHERE EXISTS (' + @cond + N');';
            EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
            IF @n > 0
            BEGIN
                INSERT @problem VALUES(N'KEPT_ROW_POINTS_TO_TABLE_WITHOUT_INT_PK', @p_full, CONCAT(N'from ', @c_full, N'.', @c_col));
                SELECT * FROM @problem;
                THROW 59506, 'A kept row references a table this script cannot track. See result set.', 1;
            END
        END
        ELSE
        BEGIN
            SET @sql = N'INSERT #keep(oid, k) SELECT DISTINCT ' + CAST(@p_oid AS NVARCHAR(20)) + N', p.' + QUOTENAME(@p_pk) + N' FROM ' + @p_full + N' p'
                     + N' WHERE EXISTS (' + @cond + N')'
                     + N' AND NOT EXISTS (SELECT 1 FROM #keep k WHERE k.oid = ' + CAST(@p_oid AS NVARCHAR(20)) + N' AND k.k = p.' + QUOTENAME(@p_pk) + N');'
                     + N' SET @n = @@ROWCOUNT;';
            EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
            SET @added += @n;
        END
        FETCH fcur INTO @c_oid, @c_full, @c_pk, @c_cat, @c_col, @p_oid, @p_full, @p_pk, @p_col;
    END
    CLOSE fcur; DEALLOCATE fcur;

    IF @added = 0 BREAK;
END
PRINT CONCAT(N'Keep-set converged in ', @round, N' round(s).');

/* =====================================================================
   4. Guard: no kept row may belong to another organization
   ===================================================================== */
DECLARE gcur CURSOR LOCAL FAST_FORWARD FOR SELECT oid, full_name, pk_col FROM #t WHERE cat <> 'M' AND has_org_col = 1 AND pk_col IS NOT NULL;
OPEN gcur; FETCH gcur INTO @oid, @full, @pk;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'SELECT @n = COUNT_BIG(1) FROM ' + @full + N' c JOIN #keep k ON k.oid = ' + CAST(@oid AS NVARCHAR(20)) + N' AND k.k = c.' + QUOTENAME(@pk)
             + N' WHERE c.organization_id IS NOT NULL AND c.organization_id <> @org;';
    EXEC sp_executesql @sql, N'@n BIGINT OUTPUT, @org BIGINT', @n = @n OUTPUT, @org = @organization_id;
    IF @n > 0 INSERT @problem VALUES(N'ROW_OF_ANOTHER_ORGANIZATION_WOULD_BE_KEPT', @full, CONCAT(@n, N' row(s)'));
    FETCH gcur INTO @oid, @full, @pk;
END
CLOSE gcur; DEALLOCATE gcur;

IF EXISTS (SELECT 1 FROM grac_practice.organization o
           WHERE o.organization_id <> @organization_id
             AND EXISTS (SELECT 1 FROM #keep k WHERE k.oid = OBJECT_ID(N'grac_practice.organization') AND k.k = o.organization_id))
    INSERT @problem VALUES(N'ANOTHER_ORGANIZATION_WOULD_BE_KEPT', N'grac_practice.organization', N'kept through a foreign key from a kept row');

IF EXISTS (SELECT 1 FROM @problem)
BEGIN
    SELECT * FROM @problem;
    THROW 59507, 'Keeping org rows would also keep rows of another organization (through foreign keys). Move the referencing table to X or C in section 1. Nothing was deleted.', 1;
END;

UPDATE t SET rows_kept = CASE WHEN t.cat = 'M' THEN t.rows_before
                              ELSE (SELECT COUNT_BIG(1) FROM #keep k WHERE k.oid = t.oid) END
FROM #t t;

/* =====================================================================
   5. Suspend triggers and foreign keys, delete
   ===================================================================== */
INSERT #trg(trigger_name, table_full)
SELECT QUOTENAME(OBJECT_SCHEMA_NAME(tr.object_id)) + N'.' + QUOTENAME(tr.name), t.full_name
FROM sys.triggers tr JOIN #t t ON t.oid = tr.parent_id
WHERE tr.is_disabled = 0 AND t.cat <> 'M' AND t.rows_before > t.rows_kept;

SELECT @sql = STRING_AGG(CAST(N'DISABLE TRIGGER ' + trigger_name + N' ON ' + table_full + N';' AS NVARCHAR(MAX)), NCHAR(10)) FROM #trg;
IF @sql IS NOT NULL EXEC sp_executesql @sql;

SELECT @sql = STRING_AGG(CAST(N'ALTER TABLE ' + f.child_full + N' NOCHECK CONSTRAINT ' + QUOTENAME(f.fk_name) + N';' AS NVARCHAR(MAX)), NCHAR(10))
FROM #fk f WHERE f.was_disabled = 0;
IF @sql IS NOT NULL EXEC sp_executesql @sql;

SET @sql = NULL;
SELECT @sql = STRING_AGG(CAST(
         CASE WHEN rows_kept = 0 OR pk_col IS NULL
              THEN N'DELETE FROM ' + full_name + N';'
              ELSE N'DELETE c FROM ' + full_name + N' c WHERE NOT EXISTS (SELECT 1 FROM #keep k WHERE k.oid = '
                   + CAST(oid AS NVARCHAR(20)) + N' AND k.k = c.' + QUOTENAME(pk_col) + N');' END
       AS NVARCHAR(MAX)), NCHAR(10))
FROM #t WHERE cat <> 'M' AND rows_before > rows_kept;
IF @sql IS NOT NULL EXEC sp_executesql @sql;

SELECT @sql = STRING_AGG(CAST(N'UPDATE #t SET rows_after = (SELECT COUNT_BIG(1) FROM ' + full_name
                              + N') WHERE oid = ' + CAST(oid AS NVARCHAR(20)) + N';' AS NVARCHAR(MAX)), NCHAR(10))
FROM #t;
EXEC sp_executesql @sql;

IF EXISTS (SELECT 1 FROM #t WHERE rows_after <> rows_kept)
BEGIN
    SELECT N'ROW_COUNT_MISMATCH' AS Problem, full_name, rows_kept, rows_after FROM #t WHERE rows_after <> rows_kept;
    THROW 59508, 'Rows remaining do not match the keep-set. Rolled back.', 1;
END;

/* =====================================================================
   6. Restore foreign keys (re-validated) and triggers
   ===================================================================== */
SELECT @sql = STRING_AGG(CAST(N'ALTER TABLE ' + f.child_full
                              + CASE WHEN f.was_untrusted = 0 THEN N' WITH CHECK' ELSE N'' END
                              + N' CHECK CONSTRAINT ' + QUOTENAME(f.fk_name) + N';' AS NVARCHAR(MAX)), NCHAR(10))
FROM #fk f WHERE f.was_disabled = 0;
IF @sql IS NOT NULL EXEC sp_executesql @sql;

SELECT @sql = STRING_AGG(CAST(N'ENABLE TRIGGER ' + trigger_name + N' ON ' + table_full + N';' AS NVARCHAR(MAX)), NCHAR(10)) FROM #trg;
IF @sql IS NOT NULL EXEC sp_executesql @sql;

INSERT @rep SELECT sch, name, cat, rows_before, rows_kept, rows_before - rows_after, rows_after FROM #t;

IF @commit = 1
BEGIN
    COMMIT TRANSACTION;
    PRINT N'COMMITTED.';
END
ELSE
BEGIN
    ROLLBACK TRANSACTION;
    PRINT N'DRY RUN - rolled back, nothing changed. Review the report, then set @commit = 1.';
END

END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'FAILED - rolled back, nothing changed.';
    THROW;
END CATCH;

/* =====================================================================
   7. Report
   ===================================================================== */
SELECT CASE WHEN @commit = 1 THEN N'DONE' ELSE N'DRY RUN' END AS Mode,
       sch AS SchemaName, name AS TableName,
       CASE cat WHEN 'M' THEN N'master' WHEN 'O' THEN N'org-scoped' WHEN 'C' THEN N'child' ELSE N'clear' END AS Category,
       rows_before AS RowsBefore, rows_deleted AS RowsDeleted, rows_after AS RowsKept,
       CASE WHEN cat = 'X' AND rows_after > 0 THEN N'kept: referenced by a kept row' ELSE N'' END AS Note
FROM @rep
WHERE rows_before > 0
ORDER BY CASE cat WHEN 'O' THEN 1 WHEN 'C' THEN 2 WHEN 'X' THEN 3 ELSE 4 END, sch, name;

SELECT Mode = CASE WHEN @commit = 1 THEN N'DONE' ELSE N'DRY RUN' END,
       TotalRowsBefore = SUM(rows_before), TotalRowsDeleted = SUM(rows_deleted), TotalRowsKept = SUM(rows_after)
FROM @rep;

SELECT N'ORG_RETAINED' AS Check_, o.organization_id, o.organization_name
FROM grac_practice.organization o;

/* =====================================================================
   8. Optional identity reseed (after commit, tables left empty only)
   ===================================================================== */
IF @commit = 1 AND @reseed_empty_tables = 1
BEGIN
    SET @sql = NULL;
    SELECT @sql = STRING_AGG(CAST(N'DBCC CHECKIDENT (''' + r.sch + N'.' + r.name + N''', RESEED, 0) WITH NO_INFOMSGS;' AS NVARCHAR(MAX)), NCHAR(10))
    FROM @rep r JOIN #t t ON t.sch = r.sch AND t.name = r.name
    WHERE r.rows_after = 0 AND r.rows_before > 0 AND t.has_identity = 1;
    IF @sql IS NOT NULL EXEC sp_executesql @sql;
    PRINT N'Identity reseeded on emptied tables.';
END
GO

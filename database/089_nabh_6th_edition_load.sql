/* =====================================================================
   089_nabh_6th_edition_load.sql

   Loads NABH Accreditation Standards for Hospitals, 6th Edition into the
   GRAC repository (Control Management, schema GRAC_New).

   GENERATED 2026-11-19 by database/tools/generate_nabh6_load.py from
   GRAC_NABH_6th_Edition_Draft_v33.xlsx. Edit the workbook and regenerate
   rather than editing this file.

   WHAT IT LOADS
   -------------
     Authority   NABH            (reused if it already exists)
     Artifact    NABH-HOSP       (reused if it already exists)
     Release     6th Edition, effective 2025-01-01, status Active
     Source Classification   Core, Commitment, Achievement, Excellence
     Source Structure        10 chapters -> 100 standards (node title = standard text)
     Source Statements       639 objective elements, classified, under their standard
     Practices               100 (codes as in the workbook: AAC-PT-001 ...)
     Obligations             700  {'Execution': 555, 'State': 114, 'Constraint': 31}
                             The workbook's 7 Event Response rows are loaded as
                             Execution: their triggers (breakdown, spill, exposure,
                             supply failure, recall) are not People / Asset events.
     Obligation -> Statement 700
     Practice   -> Statement 646
     Practice   -> Obligation matrix rows 707 (one per shared statement)

   Workbook gaps carried over (see generator output):
     - Standard IPC.6: no Standard row in the workbook; node created with its code only (add the standard text on the Source Structure screen)

   Rows are written directly as Active (no maker-checker), entered_by
   'seed-089-nabh6' -- the rollback keys on that tag.

   HOW TO RUN
   ----------
     1. Take a backup. Run on UAT first.
     2. Run as-is (@commit = 0): everything is inserted inside a transaction,
        the counts are shown, and it is ROLLED BACK.
     3. Set @commit = 1 and run again to keep it.
   The file is UTF-8 with BOM (texts carry en dashes, curly quotes). Open in
   SSMS, or:
       sqlcmd -S <server> -d <database> -f 65001 -i 089_nabh_6th_edition_load.sql

   SAFETY
   ------
   Stops before writing anything if: the release already exists, a Practice
   code is already used (any status), an obligation name already exists as
   Active, or a prerequisite migration is missing (026, 056, 079, 086).
   All or nothing: any error rolls the whole load back.

   Rollback: 089_nabh_6th_edition_load_rollback.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET NOEXEC OFF;
GO

-- ---------------------------------------------------------------------
-- Prerequisites
-- ---------------------------------------------------------------------
DECLARE @ok BIT = 1;
IF OBJECT_ID('GRAC_New.obligation_type_master','U') IS NULL
   OR OBJECT_ID('GRAC_New.obligation_state_rule','U') IS NULL
BEGIN PRINT 'ABORT (089): obligation taxonomy missing. Run 026-028 first.'; SET @ok = 0; END
IF OBJECT_ID('GRAC_New.obligation_framework_statement_map','U') IS NULL
BEGIN PRINT 'ABORT (089): obligation_framework_statement_map missing. Run 056 first.'; SET @ok = 0; END
IF OBJECT_ID('GRAC_New.framework_statement_classification_map','U') IS NULL
BEGIN PRINT 'ABORT (089): framework_statement_classification_map missing. Run 079 first.'; SET @ok = 0; END
IF COL_LENGTH('GRAC_New.obligation_requirement_release_map','framework_statement_id') IS NULL
BEGIN PRINT 'ABORT (089): obligation_requirement_release_map.framework_statement_id missing. Run 021 first.'; SET @ok = 0; END
IF COL_LENGTH('GRAC_New.requirement_obligation','keywords') IS NULL
BEGIN PRINT 'ABORT (089): keywords columns missing. Run 023 first.'; SET @ok = 0; END
IF (SELECT COUNT(*) FROM GRAC_New.obligation_type_master
    WHERE status = N'Active' AND type_code IN (N'State', N'Execution', N'Constraint')) < 3
BEGIN PRINT 'ABORT (089): obligation types State / Execution / Constraint are not all Active.'; SET @ok = 0; END
IF @ok = 0
BEGIN
    RAISERROR('089: prerequisites missing -- see messages above. Nothing was written.', 16, 1);
    SET NOEXEC ON;
END
GO

DECLARE @commit BIT = 0;   -- 0 = preview (rolled back), 1 = keep

DECLARE @by NVARCHAR(100) = N'seed-089-nabh6';
DECLARE @auth_code NVARCHAR(80)  = N'NABH';
DECLARE @art_code  NVARCHAR(100) = N'NABH-HOSP';
DECLARE @version   NVARCHAR(80)  = N'6th Edition';

-- ---------------------------------------------------------------------
-- 1. Stage the workbook
-- ---------------------------------------------------------------------
IF OBJECT_ID('tempdb..#chap') IS NOT NULL DROP TABLE #chap;
IF OBJECT_ID('tempdb..#std')  IS NOT NULL DROP TABLE #std;
IF OBJECT_ID('tempdb..#stmt') IS NOT NULL DROP TABLE #stmt;
IF OBJECT_ID('tempdb..#prac') IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#obl')  IS NOT NULL DROP TABLE #obl;
IF OBJECT_ID('tempdb..#som')  IS NOT NULL DROP TABLE #som;
IF OBJECT_ID('tempdb..#psm')  IS NOT NULL DROP TABLE #psm;
IF OBJECT_ID('tempdb..#pom')  IS NOT NULL DROP TABLE #pom;

CREATE TABLE #chap(chapter_code NVARCHAR(20) PRIMARY KEY, chapter_name NVARCHAR(500), display_order INT);
CREATE TABLE #std(std_ref NVARCHAR(40) PRIMARY KEY, chapter_code NVARCHAR(20), std_text NVARCHAR(MAX), display_order INT, src_id NVARCHAR(60));
CREATE TABLE #stmt(src_id NVARCHAR(60) PRIMARY KEY, std_ref NVARCHAR(40), stmt_ref NVARCHAR(160), stmt_title NVARCHAR(500),
                   stmt_text NVARCHAR(MAX), classification NVARCHAR(80), remarks NVARCHAR(MAX), display_order INT,
                   framework_statement_id BIGINT NULL);
CREATE TABLE #prac(code NVARCHAR(100) PRIMARY KEY, name NVARCHAR(300), statement NVARCHAR(MAX), objective NVARCHAR(MAX),
                   keywords NVARCHAR(MAX), requirement_id BIGINT NULL);
CREATE TABLE #obl(code NVARCHAR(60) PRIMARY KEY, type_code NVARCHAR(40), name NVARCHAR(500), obl_text NVARCHAR(MAX),
                  keywords NVARCHAR(MAX), remarks NVARCHAR(MAX), attribute NVARCHAR(250), operator NVARCHAR(30),
                  state_value NVARCHAR(500), unit NVARCHAR(50), tolerance NVARCHAR(200), action NVARCHAR(1000),
                  trigger_condition NVARCHAR(500), prohibited NVARCHAR(1000), scope NVARCHAR(500), obligation_id BIGINT NULL);
CREATE TABLE #som(obl_code NVARCHAR(60), src_id NVARCHAR(60), PRIMARY KEY(obl_code, src_id));
CREATE TABLE #psm(prac_code NVARCHAR(100), src_id NVARCHAR(60), PRIMARY KEY(prac_code, src_id));
CREATE TABLE #pom(prac_code NVARCHAR(100), obl_code NVARCHAR(60), src_id NVARCHAR(60), PRIMARY KEY(prac_code, obl_code, src_id));

INSERT #chap(chapter_code, chapter_name, display_order) VALUES
  (N'AAC', N'Access, Assessment and Continuity of Care', 1),
  (N'COP', N'Care of Patients', 2),
  (N'FMS', N'Facility Management and Safety', 8),
  (N'HRM', N'Human Resource Management', 9),
  (N'IPC', N'Infection Prevention and Control', 5),
  (N'MOM', N'Management of Medication', 3),
  (N'PRE', N'Patient Rights and Education', 4),
  (N'PSQ', N'Patient Safety and Quality Improvement', 6),
  (N'ROM', N'Responsibility of Management', 7),
  (N'IMS', N'Information Management System', 10);
INSERT #std(std_ref, chapter_code, std_text, display_order, src_id) VALUES
  (N'AAC.1', N'AAC', N'The organisation defines and displays the healthcare services that it provides.', 1, N'NABH6-AAC1'),
  (N'AAC.2', N'AAC', N'The organisation has a well-defined registration and admission process.', 2, N'NABH6-AAC2'),
  (N'AAC.3', N'AAC', N'There is an appropriate mechanism for transfer (in and out) or referral of patients.', 3, N'NABH6-AAC3'),
  (N'AAC.4', N'AAC', N'Patients cared for by the organisation undergo an established initial assessment.', 4, N'NABH6-AAC4'),
  (N'AAC.5', N'AAC', N'Patients cared for by the organisation undergo a regular re-assessment.', 5, N'NABH6-AAC5'),
  (N'AAC.6', N'AAC', N'Laboratory services are provided as per the scope of services of the organisation.', 6, N'NABH6-AAC6'),
  (N'AAC.7', N'AAC', N'There is an established laboratory quality assurance and safety programme.', 7, N'NABH6-AAC7'),
  (N'AAC.8', N'AAC', N'Imaging services are provided as per the scope of services of the organisation.', 8, N'NABH6-AAC8'),
  (N'AAC.9', N'AAC', N'There is an established quality assurance and safety programme for imaging services.', 9, N'NABH6-AAC9'),
  (N'AAC.10', N'AAC', N'Patient care is continuous and multi-disciplinary.', 10, N'NABH6-AAC10'),
  (N'AAC.11', N'AAC', N'The preventive and promotive health services are provided in a safe, collaborative and consistent manner.', 11, N'NABH6-AAC11'),
  (N'AAC.12', N'AAC', N'The organisation has an established discharge process.', 12, N'NABH6-AAC12'),
  (N'AAC.13', N'AAC', N'The organisation defines the content of the discharge summary.', 13, N'NABH6-AAC13'),
  (N'COP.1', N'COP', N'Uniform care to patients is provided in all settings of the organisation and is guided by written guidance.', 1, N'NABH6-COP1'),
  (N'COP.2', N'COP', N'Emergency services are provided in accordance with written guidance, applicable laws and regulations.', 2, N'NABH6-COP2'),
  (N'COP.3', N'COP', N'Ambulance services ensure safe patient transportation with appropriate care.', 3, N'NABH6-COP3'),
  (N'COP.4', N'COP', N'The organisation plans and implements mechanisms for the care of patients during community emergencies, epidemics and other disasters.', 4, N'NABH6-COP4'),
  (N'COP.5', N'COP', N'Cardio-pulmonary resuscitation services are provided uniformly across the organisation.', 5, N'NABH6-COP5'),
  (N'COP.6', N'COP', N'Nursing care is provided to patients in the organisation in consonance with clinical protocols.', 6, N'NABH6-COP6'),
  (N'COP.7', N'COP', N'Clinical procedures are performed safely.', 7, N'NABH6-COP7'),
  (N'COP.8', N'COP', N'Transfusion services are provided as per the scope of services of the organisation, safely.', 8, N'NABH6-COP8'),
  (N'COP.9', N'COP', N'The organisation provides care in intensive care and high dependency units in a systematic manner.', 9, N'NABH6-COP9'),
  (N'COP.10', N'COP', N'Organisation provides safe obstetric care.', 10, N'NABH6-COP10'),
  (N'COP.11', N'COP', N'Organisation provides safe paediatric services.', 11, N'NABH6-COP11'),
  (N'COP.12', N'COP', N'Procedural sedation is provided consistently and safely.', 12, N'NABH6-COP12'),
  (N'COP.13', N'COP', N'Anaesthesia services are provided in a consistent and safe manner.', 13, N'NABH6-COP13'),
  (N'COP.14', N'COP', N'Surgical services are provided in a consistent and safe manner.', 14, N'NABH6-COP14'),
  (N'COP.15', N'COP', N'The organ transplant programme is carried out safely.', 15, N'NABH6-COP15'),
  (N'COP.16', N'COP', N'The organisation identifies and manages patients who are at high risk of morbidity / mortality.', 16, N'NABH6-COP16'),
  (N'COP.17', N'COP', N'Pain management for patients is done in a consistent manner.', 17, N'NABH6-COP17'),
  (N'COP.18', N'COP', N'Rehabilitation services are provided to the patients in a safe, collaborative and consistent manner.', 18, N'NABH6-COP18'),
  (N'COP.19', N'COP', N'Nutritional therapy is provided to patients consistently and collaboratively.', 19, N'NABH6-COP19'),
  (N'COP.20', N'COP', N'End-of-life care is provided in a compassionate and considerate manner.', 20, N'NABH6-COP20'),
  (N'FMS.1', N'FMS', N'The organisation has a system in place to provide a safe and secure environment.', 1, N'NABH6-FMS1'),
  (N'FMS.2', N'FMS', N'The organisation’s environment and facilities operate in a planned manner and promotes environment-friendly measures.', 2, N'NABH6-FMS2'),
  (N'FMS.3', N'FMS', N'The organisation’s environment and facilities operate to ensure the safety of patients, their families, staff and visitors.', 3, N'NABH6-FMS3'),
  (N'FMS.4', N'FMS', N'The organisation has a programme for the facility, engineering support services and utility system.', 4, N'NABH6-FMS4'),
  (N'FMS.5', N'FMS', N'The organisation has a programme for medical equipment management.', 5, N'NABH6-FMS5'),
  (N'FMS.6', N'FMS', N'The organisation has a programme for medical gases, vacuum and compressed air.', 6, N'NABH6-FMS6'),
  (N'FMS.7', N'FMS', N'The organisation has plans for fire and non-fire emergencies within the facilities.', 7, N'NABH6-FMS7'),
  (N'HRM.1', N'HRM', N'The organisation has a documented system of human resource planning.', 1, N'NABH6-HRM1'),
  (N'HRM.2', N'HRM', N'The organisation implements a defined process for staff recruitment.', 2, N'NABH6-HRM2'),
  (N'HRM.3', N'HRM', N'Staff are provided induction training at the time of joining the organisation.', 3, N'NABH6-HRM3'),
  (N'HRM.4', N'HRM', N'There is an on-going programme for professional training and development of the staff.', 4, N'NABH6-HRM4'),
  (N'HRM.5', N'HRM', N'Staff are appropriately trained based on their specific job description.', 5, N'NABH6-HRM5'),
  (N'HRM.6', N'HRM', N'Staff are trained in safety and quality-related aspects.', 6, N'NABH6-HRM6'),
  (N'HRM.7', N'HRM', N'An appraisal system for evaluating the performance of staff exists as an integral part of the human resource management process.', 7, N'NABH6-HRM7'),
  (N'HRM.8', N'HRM', N'Process for disciplinary and grievance handling is defined and implemented in the organisation.', 8, N'NABH6-HRM8'),
  (N'HRM.9', N'HRM', N'The organisation addresses their health and safety needs of the staff.', 9, N'NABH6-HRM9'),
  (N'HRM.10', N'HRM', N'There is documented personal information for each staff member.', 10, N'NABH6-HRM10'),
  (N'HRM.11', N'HRM', N'There is a process for credentialing and privileging of medical professionals, permitted to provide patient care without supervision.', 11, N'NABH6-HRM11'),
  (N'HRM.12', N'HRM', N'There is a process for credentialing and privileging of nursing professionals, permitted to provide patient care without supervision.', 12, N'NABH6-HRM12'),
  (N'HRM.13', N'HRM', N'There is a process for credentialing and privileging of para-clinical professionals, permitted to provide patient care without supervision.', 13, N'NABH6-HRM13'),
  (N'IMS.1', N'IMS', N'Information needs of the patients, visitors, staff, management and external agencies are met.', 1, N'NABH6-IMS1'),
  (N'IMS.2', N'IMS', N'The organisation has processes in place for management and control of data and information.', 2, N'NABH6-IMS2'),
  (N'IMS.3', N'IMS', N'The patients cared for by the organisation have a complete and accurate medical record.', 3, N'NABH6-IMS3'),
  (N'IMS.4', N'IMS', N'The medical record reflects the continuity of care.', 4, N'NABH6-IMS4'),
  (N'IMS.5', N'IMS', N'The organisation maintains confidentiality, integrity and security of records, data and information.', 5, N'NABH6-IMS5'),
  (N'IMS.6', N'IMS', N'The organisation ensures availability of current and relevant documents, records, data and information and provides for retention of the same.', 6, N'NABH6-IMS6'),
  (N'IMS.7', N'IMS', N'The organisation carries out a review of medical records.', 7, N'NABH6-IMS7'),
  (N'IPC.1', N'IPC', N'The organisation has a comprehensive and coordinated Infection Prevention and Control (IPC) programme aimed at reducing / eliminating risks to patients, visitors, providers of care and community.', 1, N'NABH6-IPC1'),
  (N'IPC.2', N'IPC', N'The organisation provides adequate and appropriate resources for infection prevention and control.', 2, N'NABH6-IPC2'),
  (N'IPC.3', N'IPC', N'The organisation implements the infection prevention and control processes in clinical areas.', 3, N'NABH6-IPC3'),
  (N'IPC.4', N'IPC', N'The organisation implements the infection prevention and control processes in support services.', 4, N'NABH6-IPC4'),
  (N'IPC.5', N'IPC', N'The organisation takes actions to prevent healthcare associated Infections (HAI) in patients.', 5, N'NABH6-IPC5'),
  (N'IPC.6', N'IPC', N'IPC.6 - standard text missing in the source workbook; add it from the NABH standard', 6, N'NABH6-IPC6'),
  (N'IPC.7', N'IPC', N'Infection prevention measures include sterilisation and / or disinfection of instruments, equipment and devices.', 7, N'NABH6-IPC7'),
  (N'IPC.8', N'IPC', N'The organisation takes action to prevent or reduce healthcare associated infections in its staff.', 8, N'NABH6-IPC8'),
  (N'MOM.1', N'MOM', N'Pharmacy services and medication management is done safely.', 1, N'NABH6-MOM1'),
  (N'MOM.2', N'MOM', N'The organisation develops, updates and implements a hospital formulary.', 2, N'NABH6-MOM2'),
  (N'MOM.3', N'MOM', N'Medications are stored appropriately and are available where required.', 3, N'NABH6-MOM3'),
  (N'MOM.4', N'MOM', N'Medications are prescribed safely and rationally.', 4, N'NABH6-MOM4'),
  (N'MOM.5', N'MOM', N'Medication orders are written in a uniform manner.', 5, N'NABH6-MOM5'),
  (N'MOM.6', N'MOM', N'Medications are dispensed in a safe manner.', 6, N'NABH6-MOM6'),
  (N'MOM.7', N'MOM', N'Medications are administered safely.', 7, N'NABH6-MOM7'),
  (N'MOM.8', N'MOM', N'Patients are monitored after medication administration.', 8, N'NABH6-MOM8'),
  (N'MOM.9', N'MOM', N'Narcotic drugs and psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals are used in a safe manner.', 9, N'NABH6-MOM9'),
  (N'MOM.10', N'MOM', N'Implantable prosthesis and medical devices shall be used in accordance with laid down criteria.', 10, N'NABH6-MOM10'),
  (N'MOM.11', N'MOM', N'Medical supplies and consumables are stored appropriately and are available where required.', 11, N'NABH6-MOM11'),
  (N'PRE.1', N'PRE', N'The organisation protects and promotes patient and family rights and informs them about their responsibilities during care.', 1, N'NABH6-PRE1'),
  (N'PRE.2', N'PRE', N'Patient and family rights support individual beliefs, values and involve the patient and family in decision-making processes.', 2, N'NABH6-PRE2'),
  (N'PRE.3', N'PRE', N'The patient and / or family members are educated to make informed decisions and are involved in the care planning and delivery process', 3, N'NABH6-PRE3'),
  (N'PRE.4', N'PRE', N'Informed consent is obtained from the patient or family about their care.', 4, N'NABH6-PRE4'),
  (N'PRE.5', N'PRE', N'Patient and families have a right to information and education about their healthcare needs.', 5, N'NABH6-PRE5'),
  (N'PRE.6', N'PRE', N'Patients and families have a right to information on expected costs.', 6, N'NABH6-PRE6'),
  (N'PRE.7', N'PRE', N'The organisation has a mechanism to capture patient’s feedback and to redress complaints.', 7, N'NABH6-PRE7'),
  (N'PRE.8', N'PRE', N'The organisation has a system for effective communication with patients and/or families.', 8, N'NABH6-PRE8'),
  (N'PSQ.1', N'PSQ', N'The organisation implements a structured patient safety programme.', 1, N'NABH6-PSQ1'),
  (N'PSQ.2', N'PSQ', N'The organisation implements a structured quality improvement and continuous monitoring programme.', 2, N'NABH6-PSQ2'),
  (N'PSQ.3', N'PSQ', N'The organisation identifies key indicators to monitor the structures, processes and outcomes, which are used as tools for continual improvement.', 3, N'NABH6-PSQ3'),
  (N'PSQ.4', N'PSQ', N'The organisation uses appropriate quality improvement tools for its quality improvement activities.', 4, N'NABH6-PSQ4'),
  (N'PSQ.5', N'PSQ', N'There is an established system for clinical audit.', 5, N'NABH6-PSQ5'),
  (N'PSQ.6', N'PSQ', N'The patient safety and quality improvement programme are supported by the management.', 6, N'NABH6-PSQ6'),
  (N'PSQ.7', N'PSQ', N'Incidents are collected and analysed to ensure continual quality improvement.', 7, N'NABH6-PSQ7'),
  (N'ROM.1', N'ROM', N'The organisation identifies those responsible for governance and their roles are defined.', 1, N'NABH6-ROM1'),
  (N'ROM.2', N'ROM', N'Those responsible for governance manage the organisation in an ethical manner.', 2, N'NABH6-ROM2'),
  (N'ROM.3', N'ROM', N'Those responsible for governance ensure sustainability in hospitals by addressing environmental, social and economic factors from long term well-being of healthcare system and community.', 3, N'NABH6-ROM3'),
  (N'ROM.4', N'ROM', N'The organisation is headed by a leader who shall be responsible for operating the organisation on a day-to-day basis.', 4, N'NABH6-ROM4'),
  (N'ROM.5', N'ROM', N'The organisation displays professionalism in its functioning.', 5, N'NABH6-ROM5'),
  (N'ROM.6', N'ROM', N'Leadership ensures that patient-safety aspects and risk-management issues are an integral part of patient care and hospital management.', 6, N'NABH6-ROM6');
INSERT #stmt(src_id, std_ref, stmt_ref, stmt_title, stmt_text, classification, remarks, display_order) VALUES
  (N'NABH6-AAC1-OE-A', N'AAC.1', N'AAC.1.a', N'AAC.1 (a)', N'The healthcare services being provided are defined and are in consonance with the needs of the community.', N'Commitment', N'NABH source id: NABH6-AAC1-OE-A; PDF page: 69', 1),
  (N'NABH6-AAC1-OE-B', N'AAC.1', N'AAC.1.b', N'AAC.1 (b)', N'Each defined clinical service shall have diagnostic and treatment services with suitably qualified personnel who provide out-patient, in-patient, daycare and emergency cover.', N'Commitment', N'NABH source id: NABH6-AAC1-OE-B; PDF page: 69', 2),
  (N'NABH6-AAC1-OE-C', N'AAC.1', N'AAC.1.c', N'AAC.1 (c)', N'Scope of the clinical services of each department is defined.*', N'Commitment', N'NABH source id: NABH6-AAC1-OE-C; PDF page: 69; Footnote * This implies that the objective element requires documentation.', 3),
  (N'NABH6-AAC1-OE-D', N'AAC.1', N'AAC.1.d', N'AAC.1 (d)', N'The organisation’s defined clinical services are prominently displayed.', N'Commitment', N'NABH source id: NABH6-AAC1-OE-D; PDF page: 69', 4),
  (N'NABH6-AAC10-OE-A', N'AAC.10', N'AAC.10.a', N'AAC.10 (a)', N'During all phases of care, there is a qualified individual identified as responsible for the patient’s care.', N'Commitment', N'NABH source id: NABH6-AAC10-OE-A; PDF page: 75', 1),
  (N'NABH6-AAC10-OE-B', N'AAC.10', N'AAC.10.b', N'AAC.10 (b)', N'Patient care is coordinated in all care settings within the organisation.', N'Commitment', N'NABH source id: NABH6-AAC10-OE-B; PDF page: 75', 2),
  (N'NABH6-AAC10-OE-C', N'AAC.10', N'AAC.10.c', N'AAC.10 (c)', N'Information about the patient’s care and response to treatment is shared among medical, nursing and other care providers.', N'Commitment', N'NABH source id: NABH6-AAC10-OE-C; PDF page: 75', 3),
  (N'NABH6-AAC10-OE-D', N'AAC.10', N'AAC.10.d', N'AAC.10 (d)', N'The organisation implements standardised hand-over communication during each staffing shift, between shifts and during transfers between units / departments.', N'Core', N'NABH source id: NABH6-AAC10-OE-D; PDF page: 75', 4),
  (N'NABH6-AAC10-OE-E', N'AAC.10', N'AAC.10.e', N'AAC.10 (e)', N'Patient transfer within the organisation is done safely.', N'Commitment', N'NABH source id: NABH6-AAC10-OE-E; PDF page: 75', 5),
  (N'NABH6-AAC10-OE-F', N'AAC.10', N'AAC.10.f', N'AAC.10 (f)', N'Referral of patients to other departments / specialities follow written guidance. *', N'Commitment', N'NABH source id: NABH6-AAC10-OE-F; PDF page: 75; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-AAC10-OE-G', N'AAC.10', N'AAC.10.g', N'AAC.10 (g)', N'The organisation ensures predictable service delivery by adhering to defined timelines and informs the patient / family and / or caregiver whenever there is a change in schedule.', N'Achievement', N'NABH source id: NABH6-AAC10-OE-G; PDF page: 75', 7),
  (N'NABH6-AAC10-OE-H', N'AAC.10', N'AAC.10.h', N'AAC.10 (h)', N'The organisation has a mechanism in place to monitor whether an adequate clinical intervention has taken place in response to a critical value alert.', N'Excellence', N'NABH source id: NABH6-AAC10-OE-H; PDF page: 75', 8),
  (N'NABH6-AAC11-OE-A', N'AAC.11', N'AAC.11.a', N'AAC.11 (a)', N'Written guidance governs the implementation of preventive and promotive care as per the scope of services. *', N'Commitment', N'NABH source id: NABH6-AAC11-OE-A; PDF page: 75; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-AAC11-OE-B', N'AAC.11', N'AAC.11.b', N'AAC.11 (b)', N'Organisation shall define evidenced based and contextual age-appropriate screening for non- communicable diseases.', N'Commitment', N'NABH source id: NABH6-AAC11-OE-B; PDF page: 75', 2),
  (N'NABH6-AAC11-OE-C', N'AAC.11', N'AAC.11.c', N'AAC.11 (c)', N'Mental health screening and appropriate intervention is advised for patients wherever applicable.', N'Commitment', N'NABH source id: NABH6-AAC11-OE-C; PDF page: 75', 3),
  (N'NABH6-AAC11-OE-D', N'AAC.11', N'AAC.11.d', N'AAC.11 (d)', N'Evidence based and contextual paediatric and adult immunisation shall be advised wherever applicable.', N'Commitment', N'NABH source id: NABH6-AAC11-OE-D; PDF page: 75', 4),
  (N'NABH6-AAC11-OE-E', N'AAC.11', N'AAC.11.e', N'AAC.11 (e)', N'A multi-disciplinary approach is adopted in imparting health education on life-style modifications.', N'Commitment', N'NABH source id: NABH6-AAC11-OE-E; PDF page: 75', 5),
  (N'NABH6-AAC12-OE-A', N'AAC.12', N'AAC.12.a', N'AAC.12 (a)', N'The patient’s discharge process is planned in consultation with the patient and / or family.', N'Commitment', N'NABH source id: NABH6-AAC12-OE-A; PDF page: 76', 1),
  (N'NABH6-AAC12-OE-B', N'AAC.12', N'AAC.12.b', N'AAC.12 (b)', N'The discharge process is coordinated among various departments and agencies involved (including medico-legal and absconded cases). *', N'Commitment', N'NABH source id: NABH6-AAC12-OE-B; PDF page: 76; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-AAC12-OE-C', N'AAC.12', N'AAC.12.c', N'AAC.12 (c)', N'Written guidance governs the discharge of patients leaving against medical advice. *', N'Commitment', N'NABH source id: NABH6-AAC12-OE-C; PDF page: 76; Footnote * This implies that the objective element requires documentation.', 3),
  (N'NABH6-AAC12-OE-D', N'AAC.12', N'AAC.12.d', N'AAC.12 (d)', N'A discharge summary is given to all the patients leaving the organisation including patients leaving against medical advice.', N'Commitment', N'NABH source id: NABH6-AAC12-OE-D; PDF page: 76', 4),
  (N'NABH6-AAC12-OE-E', N'AAC.12', N'AAC.12.e', N'AAC.12 (e)', N'The organisation adheres to planned discharge.', N'Achievement', N'NABH source id: NABH6-AAC12-OE-E; PDF page: 76', 5),
  (N'NABH6-AAC12-OE-F', N'AAC.12', N'AAC.12.f', N'AAC.12 (f)', N'The care shall be provided by expanding access to health practices through domiciliary visits, wherever applicable.', N'Achievement', N'NABH source id: NABH6-AAC12-OE-F; PDF page: 76', 6),
  (N'NABH6-AAC12-OE-G', N'AAC.12', N'AAC.12.g', N'AAC.12 (g)', N'The organisation monitors the discharge time, sets appropriate benchmarks and makes continual improvement.', N'Commitment', N'NABH source id: NABH6-AAC12-OE-G; PDF page: 76', 7),
  (N'NABH6-AAC13-OE-A', N'AAC.13', N'AAC.13.a', N'AAC.13 (a)', N'A discharge summary is provided to the patients at the time of discharge.', N'Commitment', N'NABH source id: NABH6-AAC13-OE-A; PDF page: 77', 1),
  (N'NABH6-AAC13-OE-B', N'AAC.13', N'AAC.13.b', N'AAC.13 (b)', N'Discharge summary has a standardised content.', N'Commitment', N'NABH source id: NABH6-AAC13-OE-B; PDF page: 77', 2),
  (N'NABH6-AAC13-OE-C', N'AAC.13', N'AAC.13.c', N'AAC.13 (c)', N'Discharge summary contains follow-up advice, medication and other instructions in an understandable manner.', N'Commitment', N'NABH source id: NABH6-AAC13-OE-C; PDF page: 77', 3),
  (N'NABH6-AAC13-OE-D', N'AAC.13', N'AAC.13.d', N'AAC.13 (d)', N'Discharge summary incorporates instructions about when and how to obtain urgent care.', N'Commitment', N'NABH source id: NABH6-AAC13-OE-D; PDF page: 77', 4),
  (N'NABH6-AAC13-OE-E', N'AAC.13', N'AAC.13.e', N'AAC.13 (e)', N'In case of death, the summary of the case also includes the cause of death.', N'Commitment', N'NABH source id: NABH6-AAC13-OE-E; PDF page: 77', 5),
  (N'NABH6-AAC2-OE-A', N'AAC.2', N'AAC.2.a', N'AAC.2 (a)', N'The organisation uses written guidance for registering and admitting patients.*', N'Commitment', N'NABH source id: NABH6-AAC2-OE-A; PDF page: 69; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-AAC2-OE-B', N'AAC.2', N'AAC.2.b', N'AAC.2 (b)', N'A unique identification number is generated at the end of the registration.', N'Core', N'NABH source id: NABH6-AAC2-OE-B; PDF page: 69', 2),
  (N'NABH6-AAC2-OE-C', N'AAC.2', N'AAC.2.c', N'AAC.2 (c)', N'Patients are accepted only if the organisation can provide the required service.', N'Commitment', N'NABH source id: NABH6-AAC2-OE-C; PDF page: 69', 3),
  (N'NABH6-AAC2-OE-D', N'AAC.2', N'AAC.2.d', N'AAC.2 (d)', N'The written guidance also addresses managing patients during non-availability of beds.*', N'Commitment', N'NABH source id: NABH6-AAC2-OE-D; PDF page: 69; Footnote * This implies that the objective element requires documentation.', 4),
  (N'NABH6-AAC2-OE-E', N'AAC.2', N'AAC.2.e', N'AAC.2 (e)', N'Access to the healthcare services in the organisation is prioritised according to the clinical needs of the patient.*', N'Achievement', N'NABH source id: NABH6-AAC2-OE-E; PDF page: 69; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-AAC3-OE-A', N'AAC.3', N'AAC.3.a', N'AAC.3 (a)', N'Transfer-in of patients to the organisation is done appropriately.*', N'Commitment', N'NABH source id: NABH6-AAC3-OE-A; PDF page: 70; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-AAC3-OE-B', N'AAC.3', N'AAC.3.b', N'AAC.3 (b)', N'Transfer-out / referral of patients to another facility is done appropriately.*', N'Commitment', N'NABH source id: NABH6-AAC3-OE-B; PDF page: 70; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-AAC3-OE-C', N'AAC.3', N'AAC.3.c', N'AAC.3 (c)', N'During transfer or referral, accompanying staff are appropriate to the clinical condition of the patient.*', N'Commitment', N'NABH source id: NABH6-AAC3-OE-C; PDF page: 70; Footnote * This implies that the objective element requires documentation.', 3),
  (N'NABH6-AAC3-OE-D', N'AAC.3', N'AAC.3.d', N'AAC.3 (d)', N'The organisation gives a summary of the patient’s condition and the treatment given.*', N'Commitment', N'NABH source id: NABH6-AAC3-OE-D; PDF page: 70; Footnote * This implies that the objective element requires documentation.', 4),
  (N'NABH6-AAC4-OE-A', N'AAC.4', N'AAC.4.a', N'AAC.4 (a)', N'The initial assessment of the out-patients, daycare, in-patients and emergency patients is done in a standardised manner.*', N'Core', N'NABH source id: NABH6-AAC4-OE-A; PDF page: 70; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-AAC4-OE-B', N'AAC.4', N'AAC.4.b', N'AAC.4 (b)', N'The initial assessment is performed by qualified personnel.*', N'Commitment', N'NABH source id: NABH6-AAC4-OE-B; PDF page: 70; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-AAC4-OE-C', N'AAC.4', N'AAC.4.c', N'AAC.4 (c)', N'The initial assessment is performed within a time frame based on the needs of the patient.*', N'Commitment', N'NABH source id: NABH6-AAC4-OE-C; PDF page: 70; Footnote * This implies that the objective element requires documentation.', 3),
  (N'NABH6-AAC4-OE-D', N'AAC.4', N'AAC.4.d', N'AAC.4 (d)', N'Initial assessment of daycare and in-patients includes nursing assessment, which is done at the time of admission and documented.', N'Commitment', N'NABH source id: NABH6-AAC4-OE-D; PDF page: 70', 4),
  (N'NABH6-AAC4-OE-E', N'AAC.4', N'AAC.4.e', N'AAC.4 (e)', N'The initial assessment for in-patients results in a documented care plan.', N'Core', N'NABH source id: NABH6-AAC4-OE-E; PDF page: 70', 5),
  (N'NABH6-AAC4-OE-F', N'AAC.4', N'AAC.4.f', N'AAC.4 (f)', N'The care plan is countersigned by the clinician in-charge of the patient within 24 hours.', N'Achievement', N'NABH source id: NABH6-AAC4-OE-F; PDF page: 70', 6),
  (N'NABH6-AAC4-OE-G', N'AAC.4', N'AAC.4.g', N'AAC.4 (g)', N'The care plan includes the identification of special needs regarding care following discharge.', N'Excellence', N'NABH source id: NABH6-AAC4-OE-G; PDF page: 70', 7),
  (N'NABH6-AAC5-OE-A', N'AAC.5', N'AAC.5.a', N'AAC.5 (a)', N'Patients are re-assessed at appropriate intervals to determine their response to treatment and to plan further treatment or discharge.', N'Core', N'NABH source id: NABH6-AAC5-OE-A; PDF page: 71', 1),
  (N'NABH6-AAC5-OE-B', N'AAC.5', N'AAC.5.b', N'AAC.5 (b)', N'Out-patients are informed of their next follow-up, where appropriate.', N'Commitment', N'NABH source id: NABH6-AAC5-OE-B; PDF page: 71', 2),
  (N'NABH6-AAC5-OE-C', N'AAC.5', N'AAC.5.c', N'AAC.5 (c)', N'For in-patients during re-assessment, the care plan is monitored and modified, where found necessary.', N'Commitment', N'NABH source id: NABH6-AAC5-OE-C; PDF page: 71', 3),
  (N'NABH6-AAC5-OE-D', N'AAC.5', N'AAC.5.d', N'AAC.5 (d)', N'Staff involved in direct clinical care document re-assessments.', N'Commitment', N'NABH source id: NABH6-AAC5-OE-D; PDF page: 71', 4),
  (N'NABH6-AAC5-OE-E', N'AAC.5', N'AAC.5.e', N'AAC.5 (e)', N'The organisation lays down guidelines and implements processes to identify early warning signs of change or deterioration in clinical conditions for initiating prompt intervention.*', N'Commitment', N'NABH source id: NABH6-AAC5-OE-E; PDF page: 71; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-AAC6-OE-A', N'AAC.6', N'AAC.6.a', N'AAC.6 (a)', N'Scope of the laboratory services is commensurate to the services provided by the organisation.', N'Commitment', N'NABH source id: NABH6-AAC6-OE-A; PDF page: 71', 1),
  (N'NABH6-AAC6-OE-B', N'AAC.6', N'AAC.6.b', N'AAC.6 (b)', N'The infrastructure (physical and equipment) is adequate to provide the defined scope of services.', N'Commitment', N'NABH source id: NABH6-AAC6-OE-B; PDF page: 71', 2),
  (N'NABH6-AAC6-OE-C', N'AAC.6', N'AAC.6.c', N'AAC.6 (c)', N'Human resource is adequate to provide the defined scope of services.', N'Commitment', N'NABH source id: NABH6-AAC6-OE-C; PDF page: 71', 3),
  (N'NABH6-AAC6-OE-D', N'AAC.6', N'AAC.6.d', N'AAC.6 (d)', N'Qualified and trained personnel perform and supervise the investigations and report the results.', N'Commitment', N'NABH source id: NABH6-AAC6-OE-D; PDF page: 71', 4),
  (N'NABH6-AAC6-OE-E', N'AAC.6', N'AAC.6.e', N'AAC.6 (e)', N'Requisition for tests, collection, identification, handling, safe transportation, processing and disposal of a specimen is performed according to written guidance. *', N'Commitment', N'NABH source id: NABH6-AAC6-OE-E; PDF page: 71; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-AAC6-OE-F', N'AAC.6', N'AAC.6.f', N'AAC.6 (f)', N'Laboratory results are available within a defined time frame. *', N'Commitment', N'NABH source id: NABH6-AAC6-OE-F; PDF page: 71; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-AAC6-OE-G', N'AAC.6', N'AAC.6.g', N'AAC.6 (g)', N'Critical results are intimated to the person concerned at the earliest. *', N'Commitment', N'NABH source id: NABH6-AAC6-OE-G; PDF page: 71; Footnote * This implies that the objective element requires documentation.', 7),
  (N'NABH6-AAC6-OE-H', N'AAC.6', N'AAC.6.h', N'AAC.6 (h)', N'Results are reported in a standardised manner.', N'Commitment', N'NABH source id: NABH6-AAC6-OE-H; PDF page: 71', 8),
  (N'NABH6-AAC6-OE-I', N'AAC.6', N'AAC.6.i', N'AAC.6 (i)', N'There is a mechanism to address the recall / amendment of reports whenever applicable. *', N'Achievement', N'NABH source id: NABH6-AAC6-OE-I; PDF page: 71; Footnote * This implies that the objective element requires documentation.', 9),
  (N'NABH6-AAC6-OE-J', N'AAC.6', N'AAC.6.j', N'AAC.6 (j)', N'Laboratory tests not available in the organisation are outsourced to the organisation(s) based on their quality assurance system. *', N'Commitment', N'NABH source id: NABH6-AAC6-OE-J; PDF page: 71; Footnote * This implies that the objective element requires documentation.', 10),
  (N'NABH6-AAC7-OE-A', N'AAC.7', N'AAC.7.a', N'AAC.7 (a)', N'The laboratory quality assurance programme is implemented. *', N'Commitment', N'NABH source id: NABH6-AAC7-OE-A; PDF page: 72; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-AAC7-OE-B', N'AAC.7', N'AAC.7.b', N'AAC.7 (b)', N'The programme ensures the quality of test results through internal quality control. *', N'Commitment', N'NABH source id: NABH6-AAC7-OE-B; PDF page: 72; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-AAC7-OE-C', N'AAC.7', N'AAC.7.c', N'AAC.7 (c)', N'Laboratory participates in proficiency testing / external quality assurance scheme.', N'Commitment', N'NABH source id: NABH6-AAC7-OE-C; PDF page: 72', 3),
  (N'NABH6-AAC7-OE-D', N'AAC.7', N'AAC.7.d', N'AAC.7 (d)', N'The programme addresses the clinico-pathological meeting(s).', N'Excellence', N'NABH source id: NABH6-AAC7-OE-D; PDF page: 72', 4),
  (N'NABH6-AAC7-OE-E', N'AAC.7', N'AAC.7.e', N'AAC.7 (e)', N'The laboratory safety programme is implemented. *', N'Commitment', N'NABH source id: NABH6-AAC7-OE-E; PDF page: 72; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-AAC7-OE-F', N'AAC.7', N'AAC.7.f', N'AAC.7 (f)', N'Laboratory personnel are appropriately trained in safe practices.', N'Commitment', N'NABH source id: NABH6-AAC7-OE-F; PDF page: 72', 6),
  (N'NABH6-AAC7-OE-G', N'AAC.7', N'AAC.7.g', N'AAC.7 (g)', N'Laboratory personnel are provided with appropriate safety measures.', N'Commitment', N'NABH source id: NABH6-AAC7-OE-G; PDF page: 72', 7),
  (N'NABH6-AAC8-OE-A', N'AAC.8', N'AAC.8.a', N'AAC.8 (a)', N'Imaging services comply with legal and other requirements.', N'Core', N'NABH source id: NABH6-AAC8-OE-A; PDF page: 73', 1),
  (N'NABH6-AAC8-OE-B', N'AAC.8', N'AAC.8.b', N'AAC.8 (b)', N'Scope of the imaging services is commensurate to the services provided by the organisation.', N'Commitment', N'NABH source id: NABH6-AAC8-OE-B; PDF page: 73', 2),
  (N'NABH6-AAC8-OE-C', N'AAC.8', N'AAC.8.c', N'AAC.8 (c)', N'The infrastructure (physical and equipment) and human resources are adequate to provide for its defined scope of services.', N'Commitment', N'NABH source id: NABH6-AAC8-OE-C; PDF page: 73', 3),
  (N'NABH6-AAC8-OE-D', N'AAC.8', N'AAC.8.d', N'AAC.8 (d)', N'Qualified and trained personnel perform, supervise and interpret the investigations.', N'Commitment', N'NABH source id: NABH6-AAC8-OE-D; PDF page: 73', 4),
  (N'NABH6-AAC8-OE-E', N'AAC.8', N'AAC.8.e', N'AAC.8 (e)', N'Imaging results are available within a defined time frame. *', N'Commitment', N'NABH source id: NABH6-AAC8-OE-E; PDF page: 73; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-AAC8-OE-F', N'AAC.8', N'AAC.8.f', N'AAC.8 (f)', N'Critical results are intimated immediately to the personnel concerned. *', N'Commitment', N'NABH source id: NABH6-AAC8-OE-F; PDF page: 73; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-AAC8-OE-G', N'AAC.8', N'AAC.8.g', N'AAC.8 (g)', N'Results are reported in a standardised manner.', N'Commitment', N'NABH source id: NABH6-AAC8-OE-G; PDF page: 73', 7),
  (N'NABH6-AAC8-OE-H', N'AAC.8', N'AAC.8.h', N'AAC.8 (h)', N'There is a mechanism to address the recall / amendment of reports whenever applicable. *', N'Achievement', N'NABH source id: NABH6-AAC8-OE-H; PDF page: 73; Footnote * This implies that the objective element requires documentation.', 8),
  (N'NABH6-AAC8-OE-I', N'AAC.8', N'AAC.8.i', N'AAC.8 (i)', N'Imaging tests not available in the organisation are outsourced to the organisation(s) based on their quality assurance system.', N'Commitment', N'NABH source id: NABH6-AAC8-OE-I; PDF page: 73', 9),
  (N'NABH6-AAC9-OE-A', N'AAC.9', N'AAC.9.a', N'AAC.9 (a)', N'The quality assurance programme for imaging services is implemented. *', N'Commitment', N'NABH source id: NABH6-AAC9-OE-A; PDF page: 74; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-AAC9-OE-B', N'AAC.9', N'AAC.9.b', N'AAC.9 (b)', N'A system is in place to ensure the appropriateness of the investigations and procedures for the clinical indication.', N'Achievement', N'NABH source id: NABH6-AAC9-OE-B; PDF page: 74', 2),
  (N'NABH6-AAC9-OE-C', N'AAC.9', N'AAC.9.c', N'AAC.9 (c)', N'The programme addresses periodic internal / external peer review of imaging results using appropriate sampling.', N'Achievement', N'NABH source id: NABH6-AAC9-OE-C; PDF page: 74', 3),
  (N'NABH6-AAC9-OE-D', N'AAC.9', N'AAC.9.d', N'AAC.9 (d)', N'The programme addresses the clinico-radiological meeting(s).', N'Excellence', N'NABH source id: NABH6-AAC9-OE-D; PDF page: 74', 4),
  (N'NABH6-AAC9-OE-E', N'AAC.9', N'AAC.9.e', N'AAC.9 (e)', N'The programme includes the documentation of corrective and preventive actions. *', N'Commitment', N'NABH source id: NABH6-AAC9-OE-E; PDF page: 74; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-AAC9-OE-F', N'AAC.9', N'AAC.9.f', N'AAC.9 (f)', N'The radiation-safety programme is implemented. *', N'Commitment', N'NABH source id: NABH6-AAC9-OE-F; PDF page: 74; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-AAC9-OE-G', N'AAC.9', N'AAC.9.g', N'AAC.9 (g)', N'Patients are appropriately screened for safety / risk before imaging.', N'Commitment', N'NABH source id: NABH6-AAC9-OE-G; PDF page: 74', 7),
  (N'NABH6-AAC9-OE-H', N'AAC.9', N'AAC.9.h', N'AAC.9 (h)', N'Imaging personnel and patients use appropriate radiation- safety and monitoring devices where applicable.', N'Commitment', N'NABH source id: NABH6-AAC9-OE-H; PDF page: 74', 8),
  (N'NABH6-AAC9-OE-I', N'AAC.9', N'AAC.9.i', N'AAC.9 (i)', N'Radiation-safety and monitoring devices are periodically tested, and results are documented. *', N'Commitment', N'NABH source id: NABH6-AAC9-OE-I; PDF page: 74; Footnote * This implies that the objective element requires documentation.', 9),
  (N'NABH6-AAC9-OE-J', N'AAC.9', N'AAC.9.j', N'AAC.9 (j)', N'Imaging and ancillary personnel are trained in imaging safety practices and radiation-safety measures.', N'Commitment', N'NABH source id: NABH6-AAC9-OE-J; PDF page: 74', 10),
  (N'NABH6-AAC9-OE-K', N'AAC.9', N'AAC.9.k', N'AAC.9 (k)', N'Imaging signage is prominently displayed in all appropriate locations.', N'Commitment', N'NABH source id: NABH6-AAC9-OE-K; PDF page: 74', 11),
  (N'NABH6-COP1-OE-A', N'COP.1', N'COP.1.a', N'COP.1 (a)', N'Uniform care is provided to patients following written guidance . *', N'Commitment', N'NABH source id: NABH6-COP1-OE-A; PDF page: 83; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-COP1-OE-B', N'COP.1', N'COP.1.b', N'COP.1 (b)', N'The organisation has a uniform process for identification of patients and uses at least two identifiers.', N'Core', N'NABH source id: NABH6-COP1-OE-B; PDF page: 83', 2),
  (N'NABH6-COP1-OE-C', N'COP.1', N'COP.1.c', N'COP.1 (c)', N'The organisation implements evidence-based clinical practice guidelines and / or clinical protocols to guide uniform patient care.', N'Commitment', N'NABH source id: NABH6-COP1-OE-C; PDF page: 83', 3),
  (N'NABH6-COP1-OE-D', N'COP.1', N'COP.1.d', N'COP.1 (d)', N'Clinical care pathways are developed, consistently followed across all settings of care, and reviewed periodically.', N'Excellence', N'NABH source id: NABH6-COP1-OE-D; PDF page: 83', 4),
  (N'NABH6-COP1-OE-E', N'COP.1', N'COP.1.e', N'COP.1 (e)', N'Multi-disciplinary and multi-speciality care, where appropriate, is planned based on best clinical practices / clinical practice guidelines and delivered in a uniform manner across the organisation.', N'Excellence', N'NABH source id: NABH6-COP1-OE-E; PDF page: 83', 5),
  (N'NABH6-COP1-OE-F', N'COP.1', N'COP.1.f', N'COP.1 (f)', N'Telemedicine facility is provided safely and securely based on written guidance. *', N'Commitment', N'NABH source id: NABH6-COP1-OE-F; PDF page: 83; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-COP10-OE-A', N'COP.10', N'COP.10.a', N'COP.10 (a)', N'Obstetric services are organised and provided safely. *', N'Commitment', N'NABH source id: NABH6-COP10-OE-A; PDF page: 81', 1),
  (N'NABH6-COP10-OE-B', N'COP.10', N'COP.10.b', N'COP.10 (b)', N'The organisation identifies and, provides care to high-risk obstetric cases, and where needed, refers them to another appropriate centre.', N'Commitment', N'NABH source id: NABH6-COP10-OE-B; PDF page: 81', 2),
  (N'NABH6-COP10-OE-C', N'COP.10', N'COP.10.c', N'COP.10 (c)', N'Persons caring for high-risk obstetric cases are competent.', N'Commitment', N'NABH source id: NABH6-COP10-OE-C; PDF page: 81', 3),
  (N'NABH6-COP10-OE-D', N'COP.10', N'COP.10.d', N'COP.10 (d)', N'Ante-natal services are provided. *', N'Commitment', N'NABH source id: NABH6-COP10-OE-D; PDF page: 81', 4),
  (N'NABH6-COP10-OE-E', N'COP.10', N'COP.10.e', N'COP.10 (e)', N'Organisation encourages and welcomes the presence of a birth companion during labour.', N'Achievement', N'NABH source id: NABH6-COP10-OE-E; PDF page: 81', 5),
  (N'NABH6-COP10-OE-F', N'COP.10', N'COP.10.f', N'COP.10 (f)', N'Organisation treats pregnant woman and her companion cordially and respectfully, ensures privacy and confidentiality for pregnant woman during her stay.', N'Commitment', N'NABH source id: NABH6-COP10-OE-F; PDF page: 81', 6),
  (N'NABH6-COP10-OE-G', N'COP.10', N'COP.10.g', N'COP.10 (g)', N'The treating doctor explains danger signs and important care activities to pregnant woman and her companion.', N'Commitment', N'NABH source id: NABH6-COP10-OE-G; PDF page: 81', 7),
  (N'NABH6-COP10-OE-H', N'COP.10', N'COP.10.h', N'COP.10 (h)', N'Obstetric patient’s assessment also includes maternal nutrition.', N'Commitment', N'NABH source id: NABH6-COP10-OE-H; PDF page: 81', 8),
  (N'NABH6-COP10-OE-I', N'COP.10', N'COP.10.i', N'COP.10 (i)', N'Appropriate peri-natal and post-natal monitoring is performed.', N'Commitment', N'NABH source id: NABH6-COP10-OE-I; PDF page: 81', 9),
  (N'NABH6-COP10-OE-J', N'COP.10', N'COP.10.j', N'COP.10 (j)', N'The organisation caring for high-risk obstetric cases have the facilities to take care of neonates of such cases.', N'Commitment', N'NABH source id: NABH6-COP10-OE-J; PDF page: 81', 10),
  (N'NABH6-COP10-OE-K', N'COP.10', N'COP.10.k', N'COP.10 (k)', N'Organization shall adhere to legal and defined Assisted Reproductive Technology (ART) practices.', N'Commitment', N'NABH source id: NABH6-COP10-OE-K; PDF page: 81', 11),
  (N'NABH6-COP11-OE-A', N'COP.11', N'COP.11.a', N'COP.11 (a)', N'Paediatric services are organised and provided safely. *', N'Commitment', N'NABH source id: NABH6-COP11-OE-A; PDF page: 81', 1),
  (N'NABH6-COP11-OE-B', N'COP.11', N'COP.11.b', N'COP.11 (b)', N'Neonatal care is in consonance with the national / international guidelines. *', N'Commitment', N'NABH source id: NABH6-COP11-OE-B; PDF page: 81', 2),
  (N'NABH6-COP11-OE-C', N'COP.11', N'COP.11.c', N'COP.11 (c)', N'Those who care for children have age-specific competency.', N'Commitment', N'NABH source id: NABH6-COP11-OE-C; PDF page: 81', 3),
  (N'NABH6-COP11-OE-D', N'COP.11', N'COP.11.d', N'COP.11 (d)', N'Provisions are made for special care of children.', N'Commitment', N'NABH source id: NABH6-COP11-OE-D; PDF page: 81', 4),
  (N'NABH6-COP11-OE-E', N'COP.11', N'COP.11.e', N'COP.11 (e)', N'Paediatric assessment includes growth, developmental, immunisation and nutritional assessment.', N'Commitment', N'NABH source id: NABH6-COP11-OE-E; PDF page: 81', 5),
  (N'NABH6-COP11-OE-F', N'COP.11', N'COP.11.f', N'COP.11 (f)', N'The organisation has measures in place to prevent child / neonate abduction and abuse. *', N'Commitment', N'NABH source id: NABH6-COP11-OE-F; PDF page: 81', 6),
  (N'NABH6-COP11-OE-G', N'COP.11', N'COP.11.g', N'COP.11 (g)', N'The child’s family members are educated about nutrition, immunisation and safe parenting.', N'Commitment', N'NABH source id: NABH6-COP11-OE-G; PDF page: 81', 7),
  (N'NABH6-COP11-OE-H', N'COP.11', N'COP.11.h', N'COP.11 (h)', N'The organisation provides for adolescent friendly health care services.', N'Excellence', N'NABH source id: NABH6-COP11-OE-H; PDF page: 81', 8),
  (N'NABH6-COP12-OE-A', N'COP.12', N'COP.12.a', N'COP.12 (a)', N'Procedural sedation is administered in a consistent manner. *', N'Commitment', N'NABH source id: NABH6-COP12-OE-A; PDF page: 81', 1),
  (N'NABH6-COP12-OE-B', N'COP.12', N'COP.12.b', N'COP.12 (b)', N'Informed consent for administration of procedural sedation is obtained.', N'Commitment', N'NABH source id: NABH6-COP12-OE-B; PDF page: 81', 2),
  (N'NABH6-COP12-OE-C', N'COP.12', N'COP.12.c', N'COP.12 (c)', N'Competent and trained persons administer procedural sedation.', N'Commitment', N'NABH source id: NABH6-COP12-OE-C; PDF page: 81', 3),
  (N'NABH6-COP12-OE-D', N'COP.12', N'COP.12.d', N'COP.12 (d)', N'The person monitoring sedation is different from the person performing the procedure.', N'Commitment', N'NABH source id: NABH6-COP12-OE-D; PDF page: 81', 4),
  (N'NABH6-COP12-OE-E', N'COP.12', N'COP.12.e', N'COP.12 (e)', N'Intra-procedure monitoring includes at a minimum the heart rate, cardiac rhythm, respiratory rate, blood pressure, oxygen saturation, and level of sedation.', N'Commitment', N'NABH source id: NABH6-COP12-OE-E; PDF page: 81', 5),
  (N'NABH6-COP12-OE-F', N'COP.12', N'COP.12.f', N'COP.12 (f)', N'Patients are monitored after procedural sedation, and the same is documented.', N'Commitment', N'NABH source id: NABH6-COP12-OE-F; PDF page: 81', 6),
  (N'NABH6-COP12-OE-G', N'COP.12', N'COP.12.g', N'COP.12 (g)', N'Criteria are used to determine the appropriateness of discharge from the observation / recovery area. *', N'Commitment', N'NABH source id: NABH6-COP12-OE-G; PDF page: 81', 7),
  (N'NABH6-COP12-OE-H', N'COP.12', N'COP.12.h', N'COP.12 (h)', N'Equipment and workforce are available to manage patients who have gone into a deeper level of sedation than initially intended.', N'Commitment', N'NABH source id: NABH6-COP12-OE-H; PDF page: 81', 8),
  (N'NABH6-COP13-OE-A', N'COP.13', N'COP.13.a', N'COP.13 (a)', N'Anaesthesia services are provided in a consistent manner.*', N'Commitment', N'NABH source id: NABH6-COP13-OE-A; PDF page: 81', 1),
  (N'NABH6-COP13-OE-B', N'COP.13', N'COP.13.b', N'COP.13 (b)', N'The pre-anaesthesia assessment results in the formulation of an anaesthesia plan which is documented.', N'Core', N'NABH source id: NABH6-COP13-OE-B; PDF page: 81', 2),
  (N'NABH6-COP13-OE-C', N'COP.13', N'COP.13.c', N'COP.13 (c)', N'A pre-induction assessment is performed and documented.', N'Commitment', N'NABH source id: NABH6-COP13-OE-C; PDF page: 81', 3),
  (N'NABH6-COP13-OE-D', N'COP.13', N'COP.13.d', N'COP.13 (d)', N'The anaesthesiologist obtains informed consent for administration of anaesthesia.', N'Commitment', N'NABH source id: NABH6-COP13-OE-D; PDF page: 81', 4),
  (N'NABH6-COP13-OE-E', N'COP.13', N'COP.13.e', N'COP.13 (e)', N'During anaesthesia, monitoring includes a regular recording of temperature, heart rate, cardiac rhythm, respiratory rate, blood pressure, oxygen saturation and end-tidal carbon dioxide.', N'Core', N'NABH source id: NABH6-COP13-OE-E; PDF page: 81', 5),
  (N'NABH6-COP13-OE-F', N'COP.13', N'COP.13.f', N'COP.13 (f)', N'Patient’s post-anaesthesia status is monitored and documented.', N'Commitment', N'NABH source id: NABH6-COP13-OE-F; PDF page: 81', 6),
  (N'NABH6-COP13-OE-G', N'COP.13', N'COP.13.g', N'COP.13 (g)', N'The anaesthesiologist applies defined criteria to transfer the patient from the recovery area.', N'Commitment', N'NABH source id: NABH6-COP13-OE-G; PDF page: 81', 7),
  (N'NABH6-COP13-OE-H', N'COP.13', N'COP.13.h', N'COP.13 (h)', N'The type of anaesthesia and anaesthetic medications used are documented in the patient record.', N'Commitment', N'NABH source id: NABH6-COP13-OE-H; PDF page: 81', 8),
  (N'NABH6-COP13-OE-I', N'COP.13', N'COP.13.i', N'COP.13 (i)', N'Procedures shall comply with infection prevention and control guidelines to prevent cross-infection between patients.', N'Commitment', N'NABH source id: NABH6-COP13-OE-I; PDF page: 81', 9),
  (N'NABH6-COP13-OE-J', N'COP.13', N'COP.13.j', N'COP.13 (j)', N'Intra-operative adverse anaesthesia events are recorded and monitored.', N'Achievement', N'NABH source id: NABH6-COP13-OE-J; PDF page: 81', 10),
  (N'NABH6-COP14-OE-A', N'COP.14', N'COP.14.a', N'COP.14 (a)', N'Surgical services are provided in a consistent and safe manner. *', N'Commitment', N'NABH source id: NABH6-COP14-OE-A; PDF page: 81', 1),
  (N'NABH6-COP14-OE-B', N'COP.14', N'COP.14.b', N'COP.14 (b)', N'Surgical patients have a pre-operative assessment, a documented pre- operative diagnosis, and pre-operative instructions are provided before surgery.', N'Commitment', N'NABH source id: NABH6-COP14-OE-B; PDF page: 81', 2),
  (N'NABH6-COP14-OE-C', N'COP.14', N'COP.14.c', N'COP.14 (c)', N'Informed consent is obtained by a surgeon before the procedure.', N'Commitment', N'NABH source id: NABH6-COP14-OE-C; PDF page: 81', 3),
  (N'NABH6-COP14-OE-D', N'COP.14', N'COP.14.d', N'COP.14 (d)', N'Care is taken to prevent adverse events like the wrong site, wrong patient and wrong surgery. *', N'Core', N'NABH source id: NABH6-COP14-OE-D; PDF page: 81', 4),
  (N'NABH6-COP14-OE-E', N'COP.14', N'COP.14.e', N'COP.14 (e)', N'An operative note is documented before transfer out of patient from recovery.', N'Commitment', N'NABH source id: NABH6-COP14-OE-E; PDF page: 81', 5),
  (N'NABH6-COP14-OE-F', N'COP.14', N'COP.14.f', N'COP.14 (f)', N'Post-operative care is guided by a documented plan.', N'Commitment', N'NABH source id: NABH6-COP14-OE-F; PDF page: 81', 6),
  (N'NABH6-COP14-OE-G', N'COP.14', N'COP.14.g', N'COP.14 (g)', N'Patient, personnel and material flow conform to infection prevention and control practices.', N'Commitment', N'NABH source id: NABH6-COP14-OE-G; PDF page: 81', 7),
  (N'NABH6-COP14-OE-H', N'COP.14', N'COP.14.h', N'COP.14 (h)', N'Appropriate facilities, equipment, instruments and supplies are available in the operating theatre.', N'Commitment', N'NABH source id: NABH6-COP14-OE-H; PDF page: 81', 8),
  (N'NABH6-COP14-OE-I', N'COP.14', N'COP.14.i', N'COP.14 (i)', N'The organisation shall implement a quality assurance programme.', N'Achievement', N'NABH source id: NABH6-COP14-OE-I; PDF page: 81', 9),
  (N'NABH6-COP14-OE-J', N'COP.14', N'COP.14.j', N'COP.14 (j)', N'The quality assurance programme includes surveillance of the operation theatre environment.', N'Achievement', N'NABH source id: NABH6-COP14-OE-J; PDF page: 81', 10),
  (N'NABH6-COP15-OE-A', N'COP.15', N'COP.15.a', N'COP.15 (a)', N'The organ transplant programme shall be in consonance with the legal requirements and shall be conducted ethically.', N'Core', N'NABH source id: NABH6-COP15-OE-A; PDF page: 81', 1),
  (N'NABH6-COP15-OE-B', N'COP.15', N'COP.15.b', N'COP.15 (b)', N'Care of transplant patients is guided by clinical practice guidelines.', N'Commitment', N'NABH source id: NABH6-COP15-OE-B; PDF page: 81', 2),
  (N'NABH6-COP15-OE-C', N'COP.15', N'COP.15.c', N'COP.15 (c)', N'The organisation ensures education and counselling of recipient and donor through trained / qualified counsellors before organ transplantation.', N'Commitment', N'NABH source id: NABH6-COP15-OE-C; PDF page: 81', 3),
  (N'NABH6-COP15-OE-D', N'COP.15', N'COP.15.d', N'COP.15 (d)', N'The organisation shall take measures to create awareness regarding organ donation.', N'Core', N'NABH source id: NABH6-COP15-OE-D; PDF page: 81', 4),
  (N'NABH6-COP16-OE-A', N'COP.16', N'COP.16.a', N'COP.16 (a)', N'The organisation identifies and manages vulnerable patients. *', N'Core', N'NABH source id: NABH6-COP16-OE-A; PDF page: 81', 1),
  (N'NABH6-COP16-OE-B', N'COP.16', N'COP.16.b', N'COP.16 (b)', N'The organisation identifies and manages patients who are at a risk of fall. *', N'Core', N'NABH source id: NABH6-COP16-OE-B; PDF page: 81', 2),
  (N'NABH6-COP16-OE-C', N'COP.16', N'COP.16.c', N'COP.16 (c)', N'The organisation identifies and manages patients who are at risk of developing / worsening of pressure ulcers. *', N'Core', N'NABH source id: NABH6-COP16-OE-C; PDF page: 81', 3),
  (N'NABH6-COP16-OE-D', N'COP.16', N'COP.16.d', N'COP.16 (d)', N'The organisation identifies and manages patients who are at risk of developing deep vein thrombosis. *', N'Core', N'NABH source id: NABH6-COP16-OE-D; PDF page: 81', 4),
  (N'NABH6-COP16-OE-E', N'COP.16', N'COP.16.e', N'COP.16 (e)', N'The organisation identifies and manages patients who need restraints. *', N'Commitment', N'NABH source id: NABH6-COP16-OE-E; PDF page: 81', 5),
  (N'NABH6-COP17-OE-A', N'COP.17', N'COP.17.a', N'COP.17 (a)', N'Patients in pain are effectively managed.', N'Commitment', N'NABH source id: NABH6-COP17-OE-A; PDF page: 81', 1),
  (N'NABH6-COP17-OE-B', N'COP.17', N'COP.17.b', N'COP.17 (b)', N'Patients are screened for pain.', N'Commitment', N'NABH source id: NABH6-COP17-OE-B; PDF page: 81', 2),
  (N'NABH6-COP17-OE-C', N'COP.17', N'COP.17.c', N'COP.17 (c)', N'Patients with pain undergo detailed assessment and periodic re- assessment .', N'Commitment', N'NABH source id: NABH6-COP17-OE-C; PDF page: 81', 3),
  (N'NABH6-COP17-OE-D', N'COP.17', N'COP.17.d', N'COP.17 (d)', N'Pain alleviation measures or medications are initiated and titrated according to the patient’s need and response.', N'Commitment', N'NABH source id: NABH6-COP17-OE-D; PDF page: 81', 4),
  (N'NABH6-COP18-OE-A', N'COP.18', N'COP.18.a', N'COP.18 (a)', N'Scope of the rehabilitation services at a minimum is commensurate to the services provided by the organisation.', N'Commitment', N'NABH source id: NABH6-COP18-OE-A; PDF page: 81', 1),
  (N'NABH6-COP18-OE-B', N'COP.18', N'COP.18.b', N'COP.18 (b)', N'Rehabilitation services are provided in a consistent manner.', N'Commitment', N'NABH source id: NABH6-COP18-OE-B; PDF page: 81', 2),
  (N'NABH6-COP18-OE-C', N'COP.18', N'COP.18.c', N'COP.18 (c)', N'Care providers collaboratively plan rehabilitation services.', N'Commitment', N'NABH source id: NABH6-COP18-OE-C; PDF page: 81', 3),
  (N'NABH6-COP18-OE-D', N'COP.18', N'COP.18.d', N'COP.18 (d)', N'There are adequate space and equipment to provide rehabilitation.', N'Commitment', N'NABH source id: NABH6-COP18-OE-D; PDF page: 81', 4),
  (N'NABH6-COP18-OE-E', N'COP.18', N'COP.18.e', N'COP.18 (e)', N'Care is guided by functional assessment and periodic re-assessments which are done and documented.', N'Commitment', N'NABH source id: NABH6-COP18-OE-E; PDF page: 81', 5),
  (N'NABH6-COP18-OE-F', N'COP.18', N'COP.18.f', N'COP.18 (f)', N'Care is provided adhering to infection prevention and control and safety practices.', N'Commitment', N'NABH source id: NABH6-COP18-OE-F; PDF page: 81', 6),
  (N'NABH6-COP18-OE-G', N'COP.18', N'COP.18.g', N'COP.18 (g)', N'Care pathways are developed, implemented, and reviewed periodically.', N'Excellence', N'NABH source id: NABH6-COP18-OE-G; PDF page: 81', 7),
  (N'NABH6-COP19-OE-A', N'COP.19', N'COP.19.a', N'COP.19 (a)', N'Patients admitted to the organisation are screened for nutritional risk. *', N'Commitment', N'NABH source id: NABH6-COP19-OE-A; PDF page: 81', 1),
  (N'NABH6-COP19-OE-B', N'COP.19', N'COP.19.b', N'COP.19 (b)', N'Nutritional assessment is done for patients found at risk during nutritional screening.', N'Commitment', N'NABH source id: NABH6-COP19-OE-B; PDF page: 81', 2),
  (N'NABH6-COP19-OE-C', N'COP.19', N'COP.19.c', N'COP.19 (c)', N'The therapeutic diet is planned and provided collaboratively.', N'Commitment', N'NABH source id: NABH6-COP19-OE-C; PDF page: 81', 3),
  (N'NABH6-COP19-OE-D', N'COP.19', N'COP.19.d', N'COP.19 (d)', N'Patients receive food according to the written order for the diet.', N'Commitment', N'NABH source id: NABH6-COP19-OE-D; PDF page: 81', 4),
  (N'NABH6-COP19-OE-E', N'COP.19', N'COP.19.e', N'COP.19 (e)', N'When families provide food, they are educated about the patient’s diet limitations.', N'Commitment', N'NABH source id: NABH6-COP19-OE-E; PDF page: 81', 5),
  (N'NABH6-COP2-OE-A', N'COP.2', N'COP.2.a', N'COP.2 (a)', N'There shall be an identified area in the organisation which is easily accessible to receive and manage emergency patients, with adequate and appropriate resources.', N'Commitment', N'NABH source id: NABH6-COP2-OE-A; PDF page: 83', 1),
  (N'NABH6-COP2-OE-B', N'COP.2', N'COP.2.b', N'COP.2 (b)', N'Prevention of patient over-crowding is planned and crowd management measures are implemented.', N'Achievement', N'NABH source id: NABH6-COP2-OE-B; PDF page: 84', 2),
  (N'NABH6-COP2-OE-C', N'COP.2', N'COP.2.c', N'COP.2 (c)', N'Emergency care is provided in consonance with statutory requirements including medico-legal cases and as per written guidance. *', N'Core', N'NABH source id: NABH6-COP2-OE-C; PDF page: 84; Footnote * This implies that the objective element requires documentation.', 3),
  (N'NABH6-COP2-OE-D', N'COP.2', N'COP.2.d', N'COP.2 (d)', N'Initiation of appropriate care is guided by a system of triage. *', N'Commitment', N'NABH source id: NABH6-COP2-OE-D; PDF page: 84; Footnote * This implies that the objective element requires documentation.', 4),
  (N'NABH6-COP2-OE-E', N'COP.2', N'COP.2.e', N'COP.2 (e)', N'Patients waiting in the emergency are re-assessed as appropriate for the change in status.', N'Commitment', N'NABH source id: NABH6-COP2-OE-E; PDF page: 84', 5),
  (N'NABH6-COP2-OE-F', N'COP.2', N'COP.2.f', N'COP.2 (f)', N'Admission, discharge to home or transfer to another organisation is documented.', N'Commitment', N'NABH source id: NABH6-COP2-OE-F; PDF page: 84', 6),
  (N'NABH6-COP2-OE-G', N'COP.2', N'COP.2.g', N'COP.2 (g)', N'In case of discharge to home or transfer to another organisation, a discharge / transfer note shall be given to the patient.', N'Commitment', N'NABH source id: NABH6-COP2-OE-G; PDF page: 84', 7),
  (N'NABH6-COP2-OE-H', N'COP.2', N'COP.2.h', N'COP.2 (h)', N'The organisation shall implement a quality assurance programme. *', N'Achievement', N'NABH source id: NABH6-COP2-OE-H; PDF page: 84; Footnote * This implies that the objective element requires documentation.', 8),
  (N'NABH6-COP2-OE-I', N'COP.2', N'COP.2.i', N'COP.2 (i)', N'The organisation has systems in place for the management of patients found dead on arrival and patients who die within a few minutes of arrival. *', N'Commitment', N'NABH source id: NABH6-COP2-OE-I; PDF page: 84; Footnote * This implies that the objective element requires documentation.', 9),
  (N'NABH6-COP20-OE-A', N'COP.20', N'COP.20.a', N'COP.20 (a)', N'End-of-life care is provided in a consistent manner in the organisation. *', N'Commitment', N'NABH source id: NABH6-COP20-OE-A; PDF page: 81', 1),
  (N'NABH6-COP20-OE-B', N'COP.20', N'COP.20.b', N'COP.20 (b)', N'A multi-professional approach is used to provide end-of-life care.', N'Achievement', N'NABH source id: NABH6-COP20-OE-B; PDF page: 81', 2),
  (N'NABH6-COP20-OE-C', N'COP.20', N'COP.20.c', N'COP.20 (c)', N'End-of-life care is in consonance with the legal requirements.', N'Commitment', N'NABH source id: NABH6-COP20-OE-C; PDF page: 81', 3),
  (N'NABH6-COP20-OE-D', N'COP.20', N'COP.20.d', N'COP.20 (d)', N'End-of-life care also addresses the identification of the unique needs of such patient and family.', N'Commitment', N'NABH source id: NABH6-COP20-OE-D; PDF page: 81', 4),
  (N'NABH6-COP20-OE-E', N'COP.20', N'COP.20.e', N'COP.20 (e)', N'Symptomatic treatment is provided and where appropriate measures are taken for the alleviation of pain.', N'Commitment', N'NABH source id: NABH6-COP20-OE-E; PDF page: 81', 5),
  (N'NABH6-COP3-OE-A', N'COP.3', N'COP.3.a', N'COP.3 (a)', N'The organisation has access to ambulance services commensurate with the scope of the services provided by it.', N'Commitment', N'NABH source id: NABH6-COP3-OE-A; PDF page: 84', 1),
  (N'NABH6-COP3-OE-B', N'COP.3', N'COP.3.b', N'COP.3 (b)', N'There are adequate access and space for the ambulance(s).', N'Commitment', N'NABH source id: NABH6-COP3-OE-B; PDF page: 84', 2),
  (N'NABH6-COP3-OE-C', N'COP.3', N'COP.3.c', N'COP.3 (c)', N'The ambulance(s) is fit for purpose and is appropriately equipped.', N'Commitment', N'NABH source id: NABH6-COP3-OE-C; PDF page: 84', 3),
  (N'NABH6-COP3-OE-D', N'COP.3', N'COP.3.d', N'COP.3 (d)', N'The ambulance(s) is operated by trained personnel.', N'Commitment', N'NABH source id: NABH6-COP3-OE-D; PDF page: 84', 4),
  (N'NABH6-COP3-OE-E', N'COP.3', N'COP.3.e', N'COP.3 (e)', N'The ambulance(s) is checked daily for functioning status, medical equipment, emergency medications and consumables.', N'Commitment', N'NABH source id: NABH6-COP3-OE-E; PDF page: 84', 5),
  (N'NABH6-COP3-OE-F', N'COP.3', N'COP.3.f', N'COP.3 (f)', N'The ambulance(s) has a proper communication system. *', N'Commitment', N'NABH source id: NABH6-COP3-OE-F; PDF page: 84; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-COP3-OE-G', N'COP.3', N'COP.3.g', N'COP.3 (g)', N'The emergency department identifies opportunities to initiate treatment at the earliest when the patient is in transit to the organisation.', N'Achievement', N'NABH source id: NABH6-COP3-OE-G; PDF page: 85', 7),
  (N'NABH6-COP4-OE-A', N'COP.4', N'COP.4.a', N'COP.4 (a)', N'The organisation identifies potential community emergencies, epidemics and other disasters. *', N'Commitment', N'NABH source id: NABH6-COP4-OE-A; PDF page: 85; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-COP4-OE-B', N'COP.4', N'COP.4.b', N'COP.4 (b)', N'The organisation manages community emergencies, epidemics and other disasters as per a documented plan. *', N'Commitment', N'NABH source id: NABH6-COP4-OE-B; PDF page: 85; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-COP4-OE-C', N'COP.4', N'COP.4.c', N'COP.4 (c)', N'Provision is made for availability of medical supplies, equipment and materials during such emergencies.', N'Commitment', N'NABH source id: NABH6-COP4-OE-C; PDF page: 85', 3),
  (N'NABH6-COP4-OE-D', N'COP.4', N'COP.4.d', N'COP.4 (d)', N'The plan is tested at least twice a year.', N'Commitment', N'NABH source id: NABH6-COP4-OE-D; PDF page: 85', 4),
  (N'NABH6-COP5-OE-A', N'COP.5', N'COP.5.a', N'COP.5 (a)', N'Cardio-pulmonary resuscitation services are available and provided to patients at all times.', N'Commitment', N'NABH source id: NABH6-COP5-OE-A; PDF page: 85', 1),
  (N'NABH6-COP5-OE-B', N'COP.5', N'COP.5.b', N'COP.5 (b)', N'During cardio-pulmonary resuscitation, assigned roles and responsibilities are complied with.', N'Commitment', N'NABH source id: NABH6-COP5-OE-B; PDF page: 85', 2),
  (N'NABH6-COP5-OE-C', N'COP.5', N'COP.5.c', N'COP.5 (c)', N'Medical equipment and medications for use during cardio-pulmonary resuscitation are available in various areas of the organisation.', N'Commitment', N'NABH source id: NABH6-COP5-OE-C; PDF page: 85', 3),
  (N'NABH6-COP5-OE-D', N'COP.5', N'COP.5.d', N'COP.5 (d)', N'The events during cardio-pulmonary resuscitation are recorded.', N'Commitment', N'NABH source id: NABH6-COP5-OE-D; PDF page: 85', 4),
  (N'NABH6-COP5-OE-E', N'COP.5', N'COP.5.e', N'COP.5 (e)', N'A multi-disciplinary committee does a post-event analysis of cardio-pulmonary resuscitations.', N'Commitment', N'NABH source id: NABH6-COP5-OE-E; PDF page: 85', 5),
  (N'NABH6-COP5-OE-F', N'COP.5', N'COP.5.f', N'COP.5 (f)', N'Corrective and preventive measures are taken based on the post-event analysis.', N'Commitment', N'NABH source id: NABH6-COP5-OE-F; PDF page: 85', 6),
  (N'NABH6-COP6-OE-A', N'COP.6', N'COP.6.a', N'COP.6 (a)', N'Nursing care is provided to patients in accordance with written guidance.*', N'Commitment', N'NABH source id: NABH6-COP6-OE-A; PDF page: 86; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-COP6-OE-B', N'COP.6', N'COP.6.b', N'COP.6 (b)', N'Assignment of patient care is done as per good clinical / nursing practice.', N'Commitment', N'NABH source id: NABH6-COP6-OE-B; PDF page: 86', 2),
  (N'NABH6-COP6-OE-C', N'COP.6', N'COP.6.c', N'COP.6 (c)', N'The organisation implements acuity-based staffing to improve patient outcomes.', N'Achievement', N'NABH source id: NABH6-COP6-OE-C; PDF page: 86', 3),
  (N'NABH6-COP6-OE-D', N'COP.6', N'COP.6.d', N'COP.6 (d)', N'Nursing care is aligned and integrated with overall patient care which is documented. *', N'Commitment', N'NABH source id: NABH6-COP6-OE-D; PDF page: 86; Footnote * This implies that the objective element requires documentation.', 4),
  (N'NABH6-COP6-OE-E', N'COP.6', N'COP.6.e', N'COP.6 (e)', N'Nurses are provided with the appropriate and adequate equipment for providing safe and efficient nursing care.', N'Commitment', N'NABH source id: NABH6-COP6-OE-E; PDF page: 86', 5),
  (N'NABH6-COP6-OE-F', N'COP.6', N'COP.6.f', N'COP.6 (f)', N'Nurses are empowered to make patient care decisions within their scope of practice.', N'Commitment', N'NABH source id: NABH6-COP6-OE-F; PDF page: 86', 6),
  (N'NABH6-COP7-OE-A', N'COP.7', N'COP.7.a', N'COP.7 (a)', N'Clinical procedures are performed based on the clinical needs of the patient.', N'Commitment', N'NABH source id: NABH6-COP7-OE-A; PDF page: 86', 1),
  (N'NABH6-COP7-OE-B', N'COP.7', N'COP.7.b', N'COP.7 (b)', N'Performance of various clinical procedures is based on written guidance and done in a safe manner. *', N'Commitment', N'NABH source id: NABH6-COP7-OE-B; PDF page: 86; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-COP7-OE-C', N'COP.7', N'COP.7.c', N'COP.7 (c)', N'Qualified personnel order, plan, perform and assist in performing procedures.', N'Commitment', N'NABH source id: NABH6-COP7-OE-C; PDF page: 86', 3),
  (N'NABH6-COP7-OE-D', N'COP.7', N'COP.7.d', N'COP.7 (d)', N'Care is taken to prevent adverse events like a wrong patient, wrong procedure and wrong site. *', N'Core', N'NABH source id: NABH6-COP7-OE-D; PDF page: 87; Footnote * This implies that the objective element requires documentation.', 4),
  (N'NABH6-COP7-OE-E', N'COP.7', N'COP.7.e', N'COP.7 (e)', N'Informed consent is taken by the personnel performing the procedure, where applicable.', N'Commitment', N'NABH source id: NABH6-COP7-OE-E; PDF page: 87', 5),
  (N'NABH6-COP7-OE-F', N'COP.7', N'COP.7.f', N'COP.7 (f)', N'Patients are appropriately monitored during and after the procedure.', N'Commitment', N'NABH source id: NABH6-COP7-OE-F; PDF page: 87', 6),
  (N'NABH6-COP7-OE-G', N'COP.7', N'COP.7.g', N'COP.7 (g)', N'Procedures are documented accurately in the patient record.', N'Commitment', N'NABH source id: NABH6-COP7-OE-G; PDF page: 87', 7),
  (N'NABH6-COP8-OE-A', N'COP.8', N'COP.8.a', N'COP.8 (a)', N'Scope of transfusion services is commensurate with the services provided by the organisation.', N'Commitment', N'NABH source id: NABH6-COP8-OE-A; PDF page: 87', 1),
  (N'NABH6-COP8-OE-B', N'COP.8', N'COP.8.b', N'COP.8 (b)', N'The organisation shall establish and implement processes for blood / component collection, testing, storage and distribution under written guidance.*', N'Commitment', N'NABH source id: NABH6-COP8-OE-B; PDF page: 87; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-COP8-OE-C', N'COP.8', N'COP.8.c', N'COP.8 (c)', N'Blood and components are stored safely from the time of collection till transfusion.', N'Commitment', N'NABH source id: NABH6-COP8-OE-C; PDF page: 87', 3),
  (N'NABH6-COP8-OE-D', N'COP.8', N'COP.8.d', N'COP.8 (d)', N'The organisation ensures safe and rational use of blood and blood components. *', N'Core', N'NABH source id: NABH6-COP8-OE-D; PDF page: 87; Footnote * This implies that the objective element requires documentation.', 4),
  (N'NABH6-COP8-OE-E', N'COP.8', N'COP.8.e', N'COP.8 (e)', N'Blood / blood components are available for use in emergency and routine situations within a defined time-frame. *', N'Commitment', N'NABH source id: NABH6-COP8-OE-E; PDF page: 87; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-COP8-OE-F', N'COP.8', N'COP.8.f', N'COP.8 (f)', N'The organisation shall ensure that post-transfusion form is collected, reactions if any identified and are analysed for preventive and corrective actions. *', N'Achievement', N'NABH source id: NABH6-COP8-OE-F; PDF page: 87; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-COP8-OE-G', N'COP.8', N'COP.8.g', N'COP.8 (g)', N'The organisation shall implement a quality assurance programme. *', N'Achievement', N'NABH source id: NABH6-COP8-OE-G; PDF page: 87; Footnote * This implies that the objective element requires documentation.', 7),
  (N'NABH6-COP9-OE-A', N'COP.9', N'COP.9.a', N'COP.9 (a)', N'Care of patients in intensive care and high dependency units is provided based on written guidance. *', N'Commitment', N'NABH source id: NABH6-COP9-OE-A; PDF page: 88; Footnote * This implies that the objective element requires documentation.', 1),
  (N'NABH6-COP9-OE-B', N'COP.9', N'COP.9.b', N'COP.9 (b)', N'The defined admission and discharge criteria for intensive care and high dependency units are implemented. *', N'Commitment', N'NABH source id: NABH6-COP9-OE-B; PDF page: 88; Footnote * This implies that the objective element requires documentation.', 2),
  (N'NABH6-COP9-OE-C', N'COP.9', N'COP.9.c', N'COP.9 (c)', N'Adequate staff and equipment are available.', N'Commitment', N'NABH source id: NABH6-COP9-OE-C; PDF page: 88', 3),
  (N'NABH6-COP9-OE-D', N'COP.9', N'COP.9.d', N'COP.9 (d)', N'Defined procedures for the situation of bed shortages are followed. *', N'Commitment', N'NABH source id: NABH6-COP9-OE-D; PDF page: 88; Footnote * This implies that the objective element requires documentation.', 4),
  (N'NABH6-COP9-OE-E', N'COP.9', N'COP.9.e', N'COP.9 (e)', N'Infection prevention and control practices are followed. *', N'Commitment', N'NABH source id: NABH6-COP9-OE-E; PDF page: 88; Footnote * This implies that the objective element requires documentation.', 5),
  (N'NABH6-COP9-OE-F', N'COP.9', N'COP.9.f', N'COP.9 (f)', N'The organisation shall implement a quality assurance programme. *', N'Achievement', N'NABH source id: NABH6-COP9-OE-F; PDF page: 88; Footnote * This implies that the objective element requires documentation.', 6),
  (N'NABH6-COP9-OE-G', N'COP.9', N'COP.9.g', N'COP.9 (g)', N'The organisation has a mechanism to counsel the patient and/or family periodically.', N'Commitment', N'NABH source id: NABH6-COP9-OE-G; PDF page: 88', 7),
  (N'NABH6-FMS1-OE-A', N'FMS.1', N'FMS.1.a', N'FMS.1 (a)', N'Patient safety devices and infrastructure are installed across the organisation and inspected periodically.', N'Core', N'NABH source id: NABH6-FMS1-OE-A; PDF page: 153', 1),
  (N'NABH6-FMS1-OE-B', N'FMS.1', N'FMS.1.b', N'FMS.1 (b)', N'The organisation has facilities for the differently-abled.', N'Commitment', N'NABH source id: NABH6-FMS1-OE-B; PDF page: 153', 2),
  (N'NABH6-FMS1-OE-C', N'FMS.1', N'FMS.1.c', N'FMS.1 (c)', N'Facility inspection rounds to ensure safety are conducted at least once a month.', N'Core', N'NABH source id: NABH6-FMS1-OE-C; PDF page: 153', 3),
  (N'NABH6-FMS1-OE-D', N'FMS.1', N'FMS.1.d', N'FMS.1 (d)', N'Inspection reports of facility rounds are documented and corrective and preventive measures are undertaken.', N'Commitment', N'NABH source id: NABH6-FMS1-OE-D; PDF page: 153', 4),
  (N'NABH6-FMS1-OE-E', N'FMS.1', N'FMS.1.e', N'FMS.1 (e)', N'Before construction, renovation and expansion of the existing hospital, risk-assessment is carried out.', N'Commitment', N'NABH source id: NABH6-FMS1-OE-E; PDF page: 153', 5),
  (N'NABH6-FMS2-OE-A', N'FMS.2', N'FMS.2.a', N'FMS.2 (a)', N'Facilities and space provisions are appropriate to the scope of services.', N'Commitment', N'NABH source id: NABH6-FMS2-OE-A; PDF page: 153', 1),
  (N'NABH6-FMS2-OE-B', N'FMS.2', N'FMS.2.b', N'FMS.2 (b)', N'As built and updated drawings are maintained as per statutory requirements.', N'Commitment', N'NABH source id: NABH6-FMS2-OE-B; PDF page: 153', 2),
  (N'NABH6-FMS2-OE-C', N'FMS.2', N'FMS.2.c', N'FMS.2 (c)', N'There are internal and external sign postings in the organisation in a manner understood by the patient, families and community.', N'Core', N'NABH source id: NABH6-FMS2-OE-C; PDF page: 153', 3),
  (N'NABH6-FMS2-OE-D', N'FMS.2', N'FMS.2.d', N'FMS.2 (d)', N'Potable water and electricity are available round the clock.', N'Core', N'NABH source id: NABH6-FMS2-OE-D; PDF page: 153', 4),
  (N'NABH6-FMS2-OE-E', N'FMS.2', N'FMS.2.e', N'FMS.2 (e)', N'Alternate sources for electricity and water are provided as a backup for any failure / shortage.', N'Commitment', N'NABH source id: NABH6-FMS2-OE-E; PDF page: 154', 5),
  (N'NABH6-FMS2-OE-F', N'FMS.2', N'FMS.2.f', N'FMS.2 (f)', N'The organisation tests the functioning of these alternate sources at a predefined frequency.', N'Commitment', N'NABH source id: NABH6-FMS2-OE-F; PDF page: 154', 6),
  (N'NABH6-FMS3-OE-A', N'FMS.3', N'FMS.3.a', N'FMS.3 (a)', N'Operational planning identifies areas which need to have extra security and describes access to different areas in the hospital by staff, patients, and visitors.*', N'Commitment', N'NABH source id: NABH6-FMS3-OE-A; PDF page: 154', 1),
  (N'NABH6-FMS3-OE-B', N'FMS.3', N'FMS.3.b', N'FMS.3 (b)', N'Patient safety aspects in terms of structural safety of hospitals, especially of critical areas are considered while planning, design and construction of new hospitals and re-planning, assessment and retrofitting of existing hospitals.', N'Excellence', N'NABH source id: NABH6-FMS3-OE-B; PDF page: 154', 2),
  (N'NABH6-FMS3-OE-C', N'FMS.3', N'FMS.3.c', N'FMS.3 (c)', N'The organisation conducts electrical safety audits for the facility.', N'Commitment', N'NABH source id: NABH6-FMS3-OE-C; PDF page: 154', 3),
  (N'NABH6-FMS3-OE-D', N'FMS.3', N'FMS.3.d', N'FMS.3 (d)', N'There is a procedure which addresses the identification and disposal of material(s) not in use in the organisation. *', N'Commitment', N'NABH source id: NABH6-FMS3-OE-D; PDF page: 154', 4),
  (N'NABH6-FMS3-OE-E', N'FMS.3', N'FMS.3.e', N'FMS.3 (e)', N'Hazardous materials are identified and used safely within the organisation.*', N'Core', N'NABH source id: NABH6-FMS3-OE-E; PDF page: 154', 5),
  (N'NABH6-FMS3-OE-F', N'FMS.3', N'FMS.3.f', N'FMS.3 (f)', N'The plan for managing spills of hazardous materials is implemented. *', N'Commitment', N'NABH source id: NABH6-FMS3-OE-F; PDF page: 154', 6),
  (N'NABH6-FMS4-OE-A', N'FMS.4', N'FMS.4.a', N'FMS.4 (a)', N'The organisation plans for utility and engineering equipment in accordance with its services and strategic plan.', N'Commitment', N'NABH source id: NABH6-FMS4-OE-A; PDF page: 154', 1),
  (N'NABH6-FMS4-OE-B', N'FMS.4', N'FMS.4.b', N'FMS.4 (b)', N'Equipment is inventoried, and proper logs are maintained as required.', N'Commitment', N'NABH source id: NABH6-FMS4-OE-B; PDF page: 155', 2),
  (N'NABH6-FMS4-OE-C', N'FMS.4', N'FMS.4.c', N'FMS.4 (c)', N'The documented operational and maintenance (preventive and breakdown) plan is implemented. *', N'Core', N'NABH source id: NABH6-FMS4-OE-C; PDF page: 155', 3),
  (N'NABH6-FMS4-OE-D', N'FMS.4', N'FMS.4.d', N'FMS.4 (d)', N'Utility equipment, are periodically inspected and calibrated (wherever applicable) for their proper functioning.', N'Commitment', N'NABH source id: NABH6-FMS4-OE-D; PDF page: 155', 4),
  (N'NABH6-FMS4-OE-E', N'FMS.4', N'FMS.4.e', N'FMS.4 (e)', N'Competent personnel operate, inspect, test and maintain equipment and utility systems.', N'Commitment', N'NABH source id: NABH6-FMS4-OE-E; PDF page: 155', 5),
  (N'NABH6-FMS4-OE-F', N'FMS.4', N'FMS.4.f', N'FMS.4 (f)', N'Maintenance staff is contactable round the clock for emergency repairs.', N'Commitment', N'NABH source id: NABH6-FMS4-OE-F; PDF page: 155', 6),
  (N'NABH6-FMS4-OE-G', N'FMS.4', N'FMS.4.g', N'FMS.4 (g)', N'Downtime for critical equipment breakdowns is monitored from reporting to inspection and implementation of corrective actions.', N'Achievement', N'NABH source id: NABH6-FMS4-OE-G; PDF page: 155', 7),
  (N'NABH6-FMS4-OE-H', N'FMS.4', N'FMS.4.h', N'FMS.4 (h)', N'Written guidance supports equipment replacement, identification of unwanted material and disposal. *', N'Commitment', N'NABH source id: NABH6-FMS4-OE-H; PDF page: 155', 8),
  (N'NABH6-FMS5-OE-A', N'FMS.5', N'FMS.5.a', N'FMS.5 (a)', N'The organisation plans for medical equipment in accordance with its services and strategic plan.', N'Commitment', N'NABH source id: NABH6-FMS5-OE-A; PDF page: 155', 1),
  (N'NABH6-FMS5-OE-B', N'FMS.5', N'FMS.5.b', N'FMS.5 (b)', N'Medical equipment is inventoried and proper logs are maintained as required.', N'Commitment', N'NABH source id: NABH6-FMS5-OE-B; PDF page: 155', 2),
  (N'NABH6-FMS5-OE-C', N'FMS.5', N'FMS.5.c', N'FMS.5 (c)', N'The documented operational and maintenance (preventive and breakdown) plan for medical equipment is implemented. *', N'Core', N'NABH source id: NABH6-FMS5-OE-C; PDF page: 155', 3),
  (N'NABH6-FMS5-OE-D', N'FMS.5', N'FMS.5.d', N'FMS.5 (d)', N'Medical equipment is periodically inspected and calibrated for their proper functioning.', N'Commitment', N'NABH source id: NABH6-FMS5-OE-D; PDF page: 155', 4),
  (N'NABH6-FMS5-OE-E', N'FMS.5', N'FMS.5.e', N'FMS.5 (e)', N'Qualified and trained personnel operate and maintain medical equipment.', N'Commitment', N'NABH source id: NABH6-FMS5-OE-E; PDF page: 155', 5),
  (N'NABH6-FMS5-OE-F', N'FMS.5', N'FMS.5.f', N'FMS.5 (f)', N'Written guidance supports medical equipment replacement and disposal. *', N'Commitment', N'NABH source id: NABH6-FMS5-OE-F; PDF page: 155', 6),
  (N'NABH6-FMS5-OE-G', N'FMS.5', N'FMS.5.g', N'FMS.5 (g)', N'There is monitoring of medical equipment and medical devices related to adverse events, and compliance hazard notices on recalls.*', N'Commitment', N'NABH source id: NABH6-FMS5-OE-G; PDF page: 156', 7),
  (N'NABH6-FMS5-OE-H', N'FMS.5', N'FMS.5.h', N'FMS.5 (h)', N'Downtime for critical equipment breakdown is monitored from reporting to inspection and implementation of corrective actions.', N'Achievement', N'NABH source id: NABH6-FMS5-OE-H; PDF page: 156', 8),
  (N'NABH6-FMS6-OE-A', N'FMS.6', N'FMS.6.a', N'FMS.6 (a)', N'Written guidance governs the implementation of procurement, handling, storage, distribution, usage and replenishment of medical gases. *', N'Commitment', N'NABH source id: NABH6-FMS6-OE-A; PDF page: 156', 1),
  (N'NABH6-FMS6-OE-B', N'FMS.6', N'FMS.6.b', N'FMS.6 (b)', N'Medical gases are handled, stored, distributed and used in a safe manner.', N'Core', N'NABH source id: NABH6-FMS6-OE-B; PDF page: 156', 2),
  (N'NABH6-FMS6-OE-C', N'FMS.6', N'FMS.6.c', N'FMS.6 (c)', N'There is an operational, inspection, testing and maintenance plan for piped medical gas, compressed air and vacuum installation. *', N'Commitment', N'NABH source id: NABH6-FMS6-OE-C; PDF page: 156', 3),
  (N'NABH6-FMS6-OE-D', N'FMS.6', N'FMS.6.d', N'FMS.6 (d)', N'Alternate sources for medical gases, vacuum and compressed air are provided for, in case of failure.', N'Core', N'NABH source id: NABH6-FMS6-OE-D; PDF page: 156', 4),
  (N'NABH6-FMS6-OE-E', N'FMS.6', N'FMS.6.e', N'FMS.6 (e)', N'The organisation regularly tests the functioning of these alternate sources.', N'Commitment', N'NABH source id: NABH6-FMS6-OE-E; PDF page: 156', 5),
  (N'NABH6-FMS7-OE-A', N'FMS.7', N'FMS.7.a', N'FMS.7 (a)', N'The organisation has plans and provisions for early detection, abatement, containment of fire and evacuation in the event of fire emergencies. *', N'Core', N'NABH source id: NABH6-FMS7-OE-A; PDF page: 156', 1),
  (N'NABH6-FMS7-OE-B', N'FMS.7', N'FMS.7.b', N'FMS.7 (b)', N'The organisation has plans and provisions for identification, and management of non-fire emergencies. *', N'Core', N'NABH source id: NABH6-FMS7-OE-B; PDF page: 156', 2),
  (N'NABH6-FMS7-OE-C', N'FMS.7', N'FMS.7.c', N'FMS.7 (c)', N'The organisation has a documented and displayed exit plan in case of fire and non-fire emergencies.', N'Commitment', N'NABH source id: NABH6-FMS7-OE-C; PDF page: 157', 3),
  (N'NABH6-FMS7-OE-D', N'FMS.7', N'FMS.7.d', N'FMS.7 (d)', N'Mock drills are held at least twice a year.', N'Commitment', N'NABH source id: NABH6-FMS7-OE-D; PDF page: 157', 4),
  (N'NABH6-FMS7-OE-E', N'FMS.7', N'FMS.7.e', N'FMS.7 (e)', N'There is a maintenance plan for fire-related equipment and infrastructure *', N'Commitment', N'NABH source id: NABH6-FMS7-OE-E; PDF page: 157', 5),
  (N'NABH6-HRM1-OE-A', N'HRM.1', N'HRM.1.a', N'HRM.1 (a)', N'Human resource planning supports the organisation’s current and future ability to meet the care, treatment and service needs of the patient.', N'Commitment', N'NABH source id: NABH6-HRM1-OE-A; PDF page: 164', 1),
  (N'NABH6-HRM1-OE-B', N'HRM.1', N'HRM.1.b', N'HRM.1 (b)', N'The organisation maintains an adequate number and mix of staff to meet the care, treatment and service needs of the patient.*', N'Core', N'NABH source id: NABH6-HRM1-OE-B; PDF page: 164', 2),
  (N'NABH6-HRM1-OE-C', N'HRM.1', N'HRM.1.c', N'HRM.1 (c)', N'The organisation has contingency plans to manage long and short-term workforce shortages, including unplanned shortages.', N'Achievement', N'NABH source id: NABH6-HRM1-OE-C; PDF page: 164', 3),
  (N'NABH6-HRM1-OE-D', N'HRM.1', N'HRM.1.d', N'HRM.1 (d)', N'The job specification and job description are defined for each category of staff.', N'Commitment', N'NABH source id: NABH6-HRM1-OE-D; PDF page: 164', 4),
  (N'NABH6-HRM1-OE-E', N'HRM.1', N'HRM.1.e', N'HRM.1 (e)', N'The organisation performs a background check of new staff.', N'Commitment', N'NABH source id: NABH6-HRM1-OE-E; PDF page: 164', 5),
  (N'NABH6-HRM1-OE-F', N'HRM.1', N'HRM.1.f', N'HRM.1 (f)', N'Reporting relationships are defined for each category of staff. *', N'Commitment', N'NABH source id: NABH6-HRM1-OE-F; PDF page: 164', 6),
  (N'NABH6-HRM1-OE-G', N'HRM.1', N'HRM.1.g', N'HRM.1 (g)', N'Exit interviews are conducted and used as a tool to improve human resource practices.', N'Achievement', N'NABH source id: NABH6-HRM1-OE-G; PDF page: 164', 7),
  (N'NABH6-HRM2-OE-A', N'HRM.2', N'HRM.2.a', N'HRM.2 (a)', N'Written guidance governs the process of recruitment. *', N'Core', N'NABH source id: NABH6-HRM2-OE-A; PDF page: 164', 1),
  (N'NABH6-HRM2-OE-B', N'HRM.2', N'HRM.2.b', N'HRM.2 (b)', N'A pre-employment medical examination is conducted on the staff.', N'Commitment', N'NABH source id: NABH6-HRM2-OE-B; PDF page: 164', 2),
  (N'NABH6-HRM2-OE-C', N'HRM.2', N'HRM.2.c', N'HRM.2 (c)', N'The organisation defines and implements a code of conduct for its staff.', N'Core', N'NABH source id: NABH6-HRM2-OE-C; PDF page: 164', 3),
  (N'NABH6-HRM2-OE-D', N'HRM.2', N'HRM.2.d', N'HRM.2 (d)', N'Administrative procedures for human resource management are documented.*', N'Commitment', N'NABH source id: NABH6-HRM2-OE-D; PDF page: 165', 4),
  (N'NABH6-HRM3-OE-A', N'HRM.3', N'HRM.3.a', N'HRM.3 (a)', N'Staff are provided with induction training.', N'Core', N'NABH source id: NABH6-HRM3-OE-A; PDF page: 165', 1),
  (N'NABH6-HRM3-OE-B', N'HRM.3', N'HRM.3.b', N'HRM.3 (b)', N'The induction training includes orientation to the organisation’s vision, mission and values.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-B; PDF page: 165', 2),
  (N'NABH6-HRM3-OE-C', N'HRM.3', N'HRM.3.c', N'HRM.3 (c)', N'The induction training includes awareness on staff rights and responsibilities and patient rights and responsibilities.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-C; PDF page: 165', 3),
  (N'NABH6-HRM3-OE-D', N'HRM.3', N'HRM.3.d', N'HRM.3 (d)', N'The induction training includes training on safety.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-D; PDF page: 165', 4),
  (N'NABH6-HRM3-OE-E', N'HRM.3', N'HRM.3.e', N'HRM.3 (e)', N'The induction training includes training on cardio-pulmonary resuscitation for staff.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-E; PDF page: 165', 5),
  (N'NABH6-HRM3-OE-F', N'HRM.3', N'HRM.3.f', N'HRM.3 (f)', N'The induction training includes training in hospital infection prevention and control.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-F; PDF page: 165', 6),
  (N'NABH6-HRM3-OE-G', N'HRM.3', N'HRM.3.g', N'HRM.3 (g)', N'The induction training includes orientation to the service standards of the organisation.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-G; PDF page: 165', 7),
  (N'NABH6-HRM3-OE-H', N'HRM.3', N'HRM.3.h', N'HRM.3 (h)', N'The induction training includes an orientation on administrative procedures.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-H; PDF page: 165', 8),
  (N'NABH6-HRM3-OE-I', N'HRM.3', N'HRM.3.i', N'HRM.3 (i)', N'The induction training includes an orientation on relevant department / unit / service / programme’s policies and procedures.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-I; PDF page: 165', 9),
  (N'NABH6-HRM3-OE-J', N'HRM.3', N'HRM.3.j', N'HRM.3 (j)', N'Staff is trained on information systems, information security, information use and management.', N'Commitment', N'NABH source id: NABH6-HRM3-OE-J; PDF page: 165', 10),
  (N'NABH6-HRM4-OE-A', N'HRM.4', N'HRM.4.a', N'HRM.4 (a)', N'Written guidance governs training and development policy for the staff.*', N'Core', N'NABH source id: NABH6-HRM4-OE-A; PDF page: 166', 1),
  (N'NABH6-HRM4-OE-B', N'HRM.4', N'HRM.4.b', N'HRM.4 (b)', N'The organisation maintains the training record.', N'Commitment', N'NABH source id: NABH6-HRM4-OE-B; PDF page: 166', 2),
  (N'NABH6-HRM4-OE-C', N'HRM.4', N'HRM.4.c', N'HRM.4 (c)', N'Training also occurs when job responsibilities change/new equipment is introduced.', N'Commitment', N'NABH source id: NABH6-HRM4-OE-C; PDF page: 166', 3),
  (N'NABH6-HRM4-OE-D', N'HRM.4', N'HRM.4.d', N'HRM.4 (d)', N'Feedback mechanisms are in place for improvement of training and development programme.', N'Commitment', N'NABH source id: NABH6-HRM4-OE-D; PDF page: 166', 4),
  (N'NABH6-HRM4-OE-E', N'HRM.4', N'HRM.4.e', N'HRM.4 (e)', N'Evaluation of training effectiveness is done by the organisation.', N'Achievement', N'NABH source id: NABH6-HRM4-OE-E; PDF page: 166', 5),
  (N'NABH6-HRM4-OE-F', N'HRM.4', N'HRM.4.f', N'HRM.4 (f)', N'The organisation supports continuing professional development and learning.', N'Achievement', N'NABH source id: NABH6-HRM4-OE-F; PDF page: 166', 6),
  (N'NABH6-HRM5-OE-A', N'HRM.5', N'HRM.5.a', N'HRM.5 (a)', N'Staff involved in blood transfusion services are trained in the handling of blood and blood products.', N'Commitment', N'NABH source id: NABH6-HRM5-OE-A; PDF page: 166', 1),
  (N'NABH6-HRM5-OE-B', N'HRM.5', N'HRM.5.b', N'HRM.5 (b)', N'Staff are trained in handling vulnerable patients.', N'Commitment', N'NABH source id: NABH6-HRM5-OE-B; PDF page: 166', 2),
  (N'NABH6-HRM5-OE-C', N'HRM.5', N'HRM.5.c', N'HRM.5 (c)', N'Staff are trained in control and restraint techniques.', N'Commitment', N'NABH source id: NABH6-HRM5-OE-C; PDF page: 166', 3),
  (N'NABH6-HRM5-OE-D', N'HRM.5', N'HRM.5.d', N'HRM.5 (d)', N'Staff are trained in healthcare communication techniques.', N'Commitment', N'NABH source id: NABH6-HRM5-OE-D; PDF page: 166', 4),
  (N'NABH6-HRM5-OE-E', N'HRM.5', N'HRM.5.e', N'HRM.5 (e)', N'Staff involved in direct patient care are provided training on cardio-pulmonary resuscitation periodically.', N'Core', N'NABH source id: NABH6-HRM5-OE-E; PDF page: 166', 5),
  (N'NABH6-HRM5-OE-F', N'HRM.5', N'HRM.5.f', N'HRM.5 (f)', N'Staff are provided training on infection prevention and control.', N'Commitment', N'NABH source id: NABH6-HRM5-OE-F; PDF page: 166', 6),
  (N'NABH6-HRM6-OE-A', N'HRM.6', N'HRM.6.a', N'HRM.6 (a)', N'Staff are trained in the organisation’s safety programme.', N'Commitment', N'NABH source id: NABH6-HRM6-OE-A; PDF page: 167', 1),
  (N'NABH6-HRM6-OE-B', N'HRM.6', N'HRM.6.b', N'HRM.6 (b)', N'Staff are provided training in the detection, handling, minimisation and elimination of identified risks within the organisation’s environment.', N'Commitment', N'NABH source id: NABH6-HRM6-OE-B; PDF page: 167', 2),
  (N'NABH6-HRM6-OE-C', N'HRM.6', N'HRM.6.c', N'HRM.6 (c)', N'Staff members are made aware of procedures to follow in the event of an incident.', N'Commitment', N'NABH source id: NABH6-HRM6-OE-C; PDF page: 167', 3),
  (N'NABH6-HRM6-OE-D', N'HRM.6', N'HRM.6.d', N'HRM.6 (d)', N'Staff are trained in occupational safety aspects.', N'Commitment', N'NABH source id: NABH6-HRM6-OE-D; PDF page: 167', 4),
  (N'NABH6-HRM6-OE-E', N'HRM.6', N'HRM.6.e', N'HRM.6 (e)', N'Staff are trained in the organisation’s disaster management plan.', N'Core', N'NABH source id: NABH6-HRM6-OE-E; PDF page: 167', 5),
  (N'NABH6-HRM6-OE-F', N'HRM.6', N'HRM.6.f', N'HRM.6 (f)', N'Staff are trained in handling fire and non-fire emergencies.', N'Core', N'NABH source id: NABH6-HRM6-OE-F; PDF page: 167', 6),
  (N'NABH6-HRM6-OE-G', N'HRM.6', N'HRM.6.g', N'HRM.6 (g)', N'Staff are trained in the organisation’s quality improvement programme.', N'Commitment', N'NABH source id: NABH6-HRM6-OE-G; PDF page: 167', 7),
  (N'NABH6-HRM7-OE-A', N'HRM.7', N'HRM.7.a', N'HRM.7 (a)', N'Performance appraisal is done for staff within the organisation.*', N'Commitment', N'NABH source id: NABH6-HRM7-OE-A; PDF page: 167', 1),
  (N'NABH6-HRM7-OE-B', N'HRM.7', N'HRM.7.b', N'HRM.7 (b)', N'The staff are made aware of the system of appraisal at the time of induction.', N'Commitment', N'NABH source id: NABH6-HRM7-OE-B; PDF page: 167', 2),
  (N'NABH6-HRM7-OE-C', N'HRM.7', N'HRM.7.c', N'HRM.7 (c)', N'Performance is evaluated based on the pre-determined criteria.', N'Commitment', N'NABH source id: NABH6-HRM7-OE-C; PDF page: 167', 3),
  (N'NABH6-HRM7-OE-D', N'HRM.7', N'HRM.7.d', N'HRM.7 (d)', N'The appraisal system is used as a tool for further development.', N'Commitment', N'NABH source id: NABH6-HRM7-OE-D; PDF page: 167', 4),
  (N'NABH6-HRM7-OE-E', N'HRM.7', N'HRM.7.e', N'HRM.7 (e)', N'Performance appraisal is carried out at defined intervals and is documented.', N'Commitment', N'NABH source id: NABH6-HRM7-OE-E; PDF page: 167', 5),
  (N'NABH6-HRM8-OE-A', N'HRM.8', N'HRM.8.a', N'HRM.8 (a)', N'Written guidance governs disciplinary and grievance handling mechanisms.*', N'Commitment', N'NABH source id: NABH6-HRM8-OE-A; PDF page: 168', 1),
  (N'NABH6-HRM8-OE-B', N'HRM.8', N'HRM.8.b', N'HRM.8 (b)', N'The disciplinary and grievance handling mechanism is known to all categories of staff of the organisation.', N'Commitment', N'NABH source id: NABH6-HRM8-OE-B; PDF page: 168', 2),
  (N'NABH6-HRM8-OE-C', N'HRM.8', N'HRM.8.c', N'HRM.8 (c)', N'The disciplinary policy and procedure are based on the principles of natural justice.', N'Commitment', N'NABH source id: NABH6-HRM8-OE-C; PDF page: 168', 3),
  (N'NABH6-HRM8-OE-D', N'HRM.8', N'HRM.8.d', N'HRM.8 (d)', N'The disciplinary and grievance procedure is in consonance with the prevailing laws.', N'Core', N'NABH source id: NABH6-HRM8-OE-D; PDF page: 168', 4),
  (N'NABH6-HRM8-OE-E', N'HRM.8', N'HRM.8.e', N'HRM.8 (e)', N'There is a provision for appeals in all disciplinary cases.', N'Commitment', N'NABH source id: NABH6-HRM8-OE-E; PDF page: 168', 5),
  (N'NABH6-HRM8-OE-F', N'HRM.8', N'HRM.8.f', N'HRM.8 (f)', N'Actions are taken to redress the grievance.', N'Commitment', N'NABH source id: NABH6-HRM8-OE-F; PDF page: 168', 6),
  (N'NABH6-HRM9-OE-A', N'HRM.9', N'HRM.9.a', N'HRM.9 (a)', N'Health problems of the staff, including occupational health hazards, are taken care of in accordance with the organisation’s policy.*', N'Commitment', N'NABH source id: NABH6-HRM9-OE-A; PDF page: 168', 1),
  (N'NABH6-HRM9-OE-B', N'HRM.9', N'HRM.9.b', N'HRM.9 (b)', N'Health checks of staff dealing with direct patient care are done at least once a year and the findings / results are documented.', N'Commitment', N'NABH source id: NABH6-HRM9-OE-B; PDF page: 168', 2),
  (N'NABH6-HRM9-OE-C', N'HRM.9', N'HRM.9.c', N'HRM.9 (c)', N'Organisation provides treatment to staff who sustain workplace-related injuries.', N'Commitment', N'NABH source id: NABH6-HRM9-OE-C; PDF page: 168', 3),
  (N'NABH6-HRM9-OE-D', N'HRM.9', N'HRM.9.d', N'HRM.9 (d)', N'The organisation has measures in place for prevention and handling workplace violence.*', N'Core', N'NABH source id: NABH6-HRM9-OE-D; PDF page: 168', 4),
  (N'NABH6-HRM10-OE-A', N'HRM.10', N'HRM.10.a', N'HRM.10 (a)', N'Personal files are maintained with respect to all staff, and their confidentiality is ensured.', N'Commitment', N'NABH source id: NABH6-HRM10-OE-A; PDF page: 169', 1),
  (N'NABH6-HRM10-OE-B', N'HRM.10', N'HRM.10.b', N'HRM.10 (b)', N'The personal files contain personal information regarding the staff’s qualification, job description, verification of credentials and health status.', N'Commitment', N'NABH source id: NABH6-HRM10-OE-B; PDF page: 169', 2),
  (N'NABH6-HRM10-OE-C', N'HRM.10', N'HRM.10.c', N'HRM.10 (c)', N'Records of in-service training and education are maintained.', N'Commitment', N'NABH source id: NABH6-HRM10-OE-C; PDF page: 169', 3),
  (N'NABH6-HRM10-OE-D', N'HRM.10', N'HRM.10.d', N'HRM.10 (d)', N'Personal files contain results of all evaluations and remarks.', N'Commitment', N'NABH source id: NABH6-HRM10-OE-D; PDF page: 169', 4),
  (N'NABH6-HRM11-OE-A', N'HRM.11', N'HRM.11.a', N'HRM.11 (a)', N'Medical professionals permitted by law, regulation and the organisation provide patient care without supervision are identified.', N'Core', N'NABH source id: NABH6-HRM11-OE-A; PDF page: 169', 1),
  (N'NABH6-HRM11-OE-B', N'HRM.11', N'HRM.11.b', N'HRM.11 (b)', N'The education, registration, training and experience of the identified medical professionals are documented and updated periodically.', N'Commitment', N'NABH source id: NABH6-HRM11-OE-B; PDF page: 169', 2),
  (N'NABH6-HRM11-OE-C', N'HRM.11', N'HRM.11.c', N'HRM.11 (c)', N'The information about medical professionals is appropriately verified when possible.', N'Commitment', N'NABH source id: NABH6-HRM11-OE-C; PDF page: 169', 3),
  (N'NABH6-HRM11-OE-D', N'HRM.11', N'HRM.11.d', N'HRM.11 (d)', N'Medical professionals are granted privileges to admit and care for patients in consonance with their qualification, training, experience and registration.', N'Core', N'NABH source id: NABH6-HRM11-OE-D; PDF page: 169', 4),
  (N'NABH6-HRM11-OE-E', N'HRM.11', N'HRM.11.e', N'HRM.11 (e)', N'The requisite services to be provided by the medical professionals are known to them as well as the various departments / units of the organisation.', N'Commitment', N'NABH source id: NABH6-HRM11-OE-E; PDF page: 169', 5),
  (N'NABH6-HRM11-OE-F', N'HRM.11', N'HRM.11.f', N'HRM.11 (f)', N'Medical professionals admit and care for patients as per their privileging.', N'Commitment', N'NABH source id: NABH6-HRM11-OE-F; PDF page: 169', 6),
  (N'NABH6-HRM12-OE-A', N'HRM.12', N'HRM.12.a', N'HRM.12 (a)', N'Nursing staff permitted by law, regulation and the organisation to provide patient care without supervision are identified.', N'Core', N'NABH source id: NABH6-HRM12-OE-A; PDF page: 170', 1),
  (N'NABH6-HRM12-OE-B', N'HRM.12', N'HRM.12.b', N'HRM.12 (b)', N'The education, registration, training and experience of nursing staff are documented and updated periodically.', N'Commitment', N'NABH source id: NABH6-HRM12-OE-B; PDF page: 170', 2),
  (N'NABH6-HRM12-OE-C', N'HRM.12', N'HRM.12.c', N'HRM.12 (c)', N'The information about the nursing staff is appropriately verified when possible.', N'Commitment', N'NABH source id: NABH6-HRM12-OE-C; PDF page: 170', 3),
  (N'NABH6-HRM12-OE-D', N'HRM.12', N'HRM.12.d', N'HRM.12 (d)', N'Nursing staff are granted privileges in consonance with their qualification, training, experience and registration.', N'Core', N'NABH source id: NABH6-HRM12-OE-D; PDF page: 170', 4),
  (N'NABH6-HRM12-OE-E', N'HRM.12', N'HRM.12.e', N'HRM.12 (e)', N'The requisite services to be provided by the nursing staff are known to them as well as the concerned departments / units of the organisation.', N'Commitment', N'NABH source id: NABH6-HRM12-OE-E; PDF page: 170', 5),
  (N'NABH6-HRM12-OE-F', N'HRM.12', N'HRM.12.f', N'HRM.12 (f)', N'Nursing professionals care for patients as per their privileging.', N'Commitment', N'NABH source id: NABH6-HRM12-OE-F; PDF page: 170', 6),
  (N'NABH6-HRM13-OE-A', N'HRM.13', N'HRM.13.a', N'HRM.13 (a)', N'Para-clinical professionals permitted by law, regulation and the organisation to provide patient care without supervision are identified.', N'Core', N'NABH source id: NABH6-HRM13-OE-A; PDF page: 170', 1),
  (N'NABH6-HRM13-OE-B', N'HRM.13', N'HRM.13.b', N'HRM.13 (b)', N'The education, registration, training and experience of para-clinical professionals are appropriately verified, documented and updated periodically.', N'Commitment', N'NABH source id: NABH6-HRM13-OE-B; PDF page: 170', 2),
  (N'NABH6-HRM13-OE-C', N'HRM.13', N'HRM.13.c', N'HRM.13 (c)', N'Para-clinical professionals are granted privileges in consonance with their qualification, training, experience and registration.', N'Core', N'NABH source id: NABH6-HRM13-OE-C; PDF page: 170', 3),
  (N'NABH6-HRM13-OE-D', N'HRM.13', N'HRM.13.d', N'HRM.13 (d)', N'The requisite services to be provided by the para-clinical professionals are known to them as well as the concerned departments/units of the organisation.', N'Commitment', N'NABH source id: NABH6-HRM13-OE-D; PDF page: 171', 4),
  (N'NABH6-HRM13-OE-E', N'HRM.13', N'HRM.13.e', N'HRM.13 (e)', N'Para-clinical professionals care for patients as per their privileging.', N'Commitment', N'NABH source id: NABH6-HRM13-OE-E; PDF page: 171', 5),
  (N'NABH6-IPC6-OE-C', N'IPC.6', N'IPC.6.c', N'IPC.6 (c)', N'Surveillance is directed towards the identified high-risk activities.', N'Commitment', N'NABH source id: NABH6-IPC6-OE-C; PDF page: 127', 3),
  (N'NABH6-IPC6-OE-D', N'IPC.6', N'IPC.6.d', N'IPC.6 (d)', N'Surveillance includes monitoring compliance with hand-hygiene guidelines.', N'Core', N'NABH source id: NABH6-IPC6-OE-D; PDF page: 127', 4),
  (N'NABH6-IPC6-OE-E', N'IPC.6', N'IPC.6.e', N'IPC.6 (e)', N'Surveillance includes mechanisms to capture the occurrence of multi-drug-resistant organisms.', N'Achievement', N'NABH source id: NABH6-IPC6-OE-E; PDF page: 127', 5),
  (N'NABH6-IPC6-OE-F', N'IPC.6', N'IPC.6.f', N'IPC.6 (f)', N'Surveillance includes monitoring the effectiveness of housekeeping services.', N'Core', N'NABH source id: NABH6-IPC6-OE-F; PDF page: 127', 6),
  (N'NABH6-IPC6-OE-G', N'IPC.6', N'IPC.6.g', N'IPC.6 (g)', N'Feedback regarding surveillance data is provided regularly to the appropriate health care provider.', N'Commitment', N'NABH source id: NABH6-IPC6-OE-G; PDF page: 127', 7),
  (N'NABH6-IPC6-OE-H', N'IPC.6', N'IPC.6.h', N'IPC.6 (h)', N'The organisation identifies and takes appropriate action to control outbreaks of infections. *', N'Commitment', N'NABH source id: NABH6-IPC6-OE-H; PDF page: 127', 8),
  (N'NABH6-IPC6-OE-I', N'IPC.6', N'IPC.6.i', N'IPC.6 (i)', N'Surveillance data is analysed and appropriate corrective and preventive actions are taken.', N'Commitment', N'NABH source id: NABH6-IPC6-OE-I; PDF page: 127', 9),
  (N'NABH6-IPC7-OE-A', N'IPC.7', N'IPC.7.a', N'IPC.7 (a)', N'The organisation provides adequate space and appropriate zoning for sterilisation activities.', N'Commitment', N'NABH source id: NABH6-IPC7-OE-A; PDF page: 128', 1),
  (N'NABH6-IPC7-OE-B', N'IPC.7', N'IPC.7.b', N'IPC.7 (b)', N'Cleaning, packing, disinfection and / or sterilisation, storing and the issue of items is done as per the written guidance. *', N'Core', N'NABH source id: NABH6-IPC7-OE-B; PDF page: 128', 2),
  (N'NABH6-IPC7-OE-C', N'IPC.7', N'IPC.7.c', N'IPC.7 (c)', N'Reprocessing of instruments, equipment and devices are done as per written guidance. *', N'Commitment', N'NABH source id: NABH6-IPC7-OE-C; PDF page: 128', 3),
  (N'NABH6-IPC7-OE-D', N'IPC.7', N'IPC.7.d', N'IPC.7 (d)', N'Regular validation tests for sterilisation are carried out and documented. *', N'Commitment', N'NABH source id: NABH6-IPC7-OE-D; PDF page: 128', 4),
  (N'NABH6-IPC7-OE-E', N'IPC.7', N'IPC.7.e', N'IPC.7 (e)', N'The established recall procedure is implemented when a breakdown in the sterilisation system is identified. *', N'Commitment', N'NABH source id: NABH6-IPC7-OE-E; PDF page: 128', 5),
  (N'NABH6-IPC8-OE-A', N'IPC.8', N'IPC.8.a', N'IPC.8 (a)', N'The organisation implements occupational health and safety practices as per written guidance to reduce the risk of transmitting microorganisms among health care providers. *', N'Commitment', N'NABH source id: NABH6-IPC8-OE-A; PDF page: 128', 1),
  (N'NABH6-IPC8-OE-B', N'IPC.8', N'IPC.8.b', N'IPC.8 (b)', N'The organisation implements an immunisation policy for its staff.*', N'Commitment', N'NABH source id: NABH6-IPC8-OE-B; PDF page: 128', 2),
  (N'NABH6-IPC8-OE-C', N'IPC.8', N'IPC.8.c', N'IPC.8 (c)', N'The organisation implements work restrictions for health care providers with transmissible infections.', N'Achievement', N'NABH source id: NABH6-IPC8-OE-C; PDF page: 128', 3),
  (N'NABH6-IPC8-OE-D', N'IPC.8', N'IPC.8.d', N'IPC.8 (d)', N'The organisation implements measures for blood and body fluid exposure prevention.', N'Commitment', N'NABH source id: NABH6-IPC8-OE-D; PDF page: 128', 4),
  (N'NABH6-IPC8-OE-E', N'IPC.8', N'IPC.8.e', N'IPC.8 (e)', N'Appropriate post-exposure prophylaxis is provided to all staff members concerned. *', N'Commitment', N'NABH source id: NABH6-IPC8-OE-E; PDF page: 128', 5),
  (N'NABH6-MOM1-OE-A', N'MOM.1', N'MOM.1.a', N'MOM.1 (a)', N'Pharmacy services and medication management are implemented following written guidance. *', N'Commitment', N'NABH source id: NABH6-MOM1-OE-A; PDF page: 103', 1),
  (N'NABH6-MOM1-OE-B', N'MOM.1', N'MOM.1.b', N'MOM.1 (b)', N'A multi-disciplinary committee guides the formulation and implementation of pharmacy services and medication management.', N'Commitment', N'NABH source id: NABH6-MOM1-OE-B; PDF page: 103', 2),
  (N'NABH6-MOM1-OE-C', N'MOM.1', N'MOM.1.c', N'MOM.1 (c)', N'The multi-disciplinary committee updates medication management processes.', N'Achievement', N'NABH source id: NABH6-MOM1-OE-C; PDF page: 103', 3),
  (N'NABH6-MOM1-OE-D', N'MOM.1', N'MOM.1.d', N'MOM.1 (d)', N'There is a procedure to obtain medications when the pharmacy is closed or in case of stock outs. *', N'Commitment', N'NABH source id: NABH6-MOM1-OE-D; PDF page: 103', 4),
  (N'NABH6-MOM1-OE-E', N'MOM.1', N'MOM.1.e', N'MOM.1 (e)', N'The organisation has a mechanism to inform relevant staff of key changes in pharmacy services and medication management to ensure uninterrupted and safe care.', N'Commitment', N'NABH source id: NABH6-MOM1-OE-E; PDF page: 103', 5),
  (N'NABH6-MOM10-OE-A', N'MOM.10', N'MOM.10.a', N'MOM.10 (a)', N'Usage of implantable prosthesis and medical devices is guided by scientific criteria for each item and national / international recognised guidelines / approvals for such specific item(s).', N'Commitment', N'NABH source id: NABH6-MOM10-OE-A; PDF page: 108', 1),
  (N'NABH6-MOM10-OE-B', N'MOM.10', N'MOM.10.b', N'MOM.10 (b)', N'The organisation implements a mechanism for the usage of the implantable prosthesis and medical devices. *', N'Commitment', N'NABH source id: NABH6-MOM10-OE-B; PDF page: 108', 2),
  (N'NABH6-MOM10-OE-C', N'MOM.10', N'MOM.10.c', N'MOM.10 (c)', N'Patient and his / her family are counselled for the usage of the implantable prosthesis and medical device, including precautions if any.', N'Commitment', N'NABH source id: NABH6-MOM10-OE-C; PDF page: 108', 3),
  (N'NABH6-MOM10-OE-D', N'MOM.10', N'MOM.10.d', N'MOM.10 (d)', N'The batch and the serial number of the implantable prosthesis and medical devices are recorded in the patient’s medical record, the master logbook and the discharge summary.', N'Commitment', N'NABH source id: NABH6-MOM10-OE-D; PDF page: 108', 4),
  (N'NABH6-MOM10-OE-E', N'MOM.10', N'MOM.10.e', N'MOM.10 (e)', N'Process of recall of implantable prosthesis and medical devices are handled effectively. *', N'Achievement', N'NABH source id: NABH6-MOM10-OE-E; PDF page: 108', 5),
  (N'NABH6-MOM11-OE-A', N'MOM.11', N'MOM.11.a', N'MOM.11 (a)', N'The organisation adheres to the defined process for the acquisition of medical supplies and consumables. *', N'Commitment', N'NABH source id: NABH6-MOM11-OE-A; PDF page: 109', 1),
  (N'NABH6-MOM11-OE-B', N'MOM.11', N'MOM.11.b', N'MOM.11 (b)', N'Medical supplies and consumables are used in a safe manner, where appropriate.', N'Commitment', N'NABH source id: NABH6-MOM11-OE-B; PDF page: 109', 2),
  (N'NABH6-MOM11-OE-C', N'MOM.11', N'MOM.11.c', N'MOM.11 (c)', N'Medical supplies and consumables are stored in a clean, safe and secure environment; incorporating the manufacturer’s recommendation(s).', N'Commitment', N'NABH source id: NABH6-MOM11-OE-C; PDF page: 109', 3),
  (N'NABH6-MOM11-OE-D', N'MOM.11', N'MOM.11.d', N'MOM.11 (d)', N'Sound inventory control practices guide storage of medical supplies and consumables.', N'Commitment', N'NABH source id: NABH6-MOM11-OE-D; PDF page: 109', 4),
  (N'NABH6-MOM11-OE-E', N'MOM.11', N'MOM.11.e', N'MOM.11 (e)', N'There is a mechanism in place to verify the condition of medical supplies and consumables.', N'Commitment', N'NABH source id: NABH6-MOM11-OE-E; PDF page: 109', 5),
  (N'NABH6-MOM2-OE-A', N'MOM.2', N'MOM.2.a', N'MOM.2 (a)', N'A list of medications appropriate for the patients and as per the scope of the organisation’s clinical services is developed collaboratively by the multi-disciplinary committee.', N'Core', N'NABH source id: NABH6-MOM2-OE-A; PDF page: 103', 1),
  (N'NABH6-MOM2-OE-B', N'MOM.2', N'MOM.2.b', N'MOM.2 (b)', N'The list is reviewed and updated collaboratively by the multi-disciplinary committee at least annually.', N'Commitment', N'NABH source id: NABH6-MOM2-OE-B; PDF page: 103', 2),
  (N'NABH6-MOM2-OE-C', N'MOM.2', N'MOM.2.c', N'MOM.2 (c)', N'The current formulary is available for clinicians to refer to.', N'Commitment', N'NABH source id: NABH6-MOM2-OE-C; PDF page: 103', 3),
  (N'NABH6-MOM2-OE-D', N'MOM.2', N'MOM.2.d', N'MOM.2 (d)', N'The clinicians adhere to the current formulary.', N'Achievement', N'NABH source id: NABH6-MOM2-OE-D; PDF page: 103', 4),
  (N'NABH6-MOM2-OE-E', N'MOM.2', N'MOM.2.e', N'MOM.2 (e)', N'The organisation adheres to the procedure for the acquisition of formulary medications. *', N'Commitment', N'NABH source id: NABH6-MOM2-OE-E; PDF page: 103', 5),
  (N'NABH6-MOM2-OE-F', N'MOM.2', N'MOM.2.f', N'MOM.2 (f)', N'The organisation adheres to the procedure to obtain medications not listed in the formulary. *', N'Commitment', N'NABH source id: NABH6-MOM2-OE-F; PDF page: 103', 6),
  (N'NABH6-MOM3-OE-A', N'MOM.3', N'MOM.3.a', N'MOM.3 (a)', N'Medications are stored in a clean, safe and secure environment while incorporating the manufacturer’s recommendation(s).', N'Core', N'NABH source id: NABH6-MOM3-OE-A; PDF page: 104', 1),
  (N'NABH6-MOM3-OE-B', N'MOM.3', N'MOM.3.b', N'MOM.3 (b)', N'Sound inventory control practices guide the storage of medications throughout the organisation.', N'Commitment', N'NABH source id: NABH6-MOM3-OE-B; PDF page: 104', 2),
  (N'NABH6-MOM3-OE-C', N'MOM.3', N'MOM.3.c', N'MOM.3 (c)', N'The organisation defines and updates its list of high-risk medication(s). *', N'Core', N'NABH source id: NABH6-MOM3-OE-C; PDF page: 104', 3),
  (N'NABH6-MOM3-OE-D', N'MOM.3', N'MOM.3.d', N'MOM.3 (d)', N'High-risk medications are stored in areas of the organisation where it is clinically necessary.', N'Achievement', N'NABH source id: NABH6-MOM3-OE-D; PDF page: 104', 4),
  (N'NABH6-MOM3-OE-E', N'MOM.3', N'MOM.3.e', N'MOM.3 (e)', N'High-risk medications including look-alike, sound-alike medications and different concentrations of the same medication are stored physically apart from each other. *', N'Core', N'NABH source id: NABH6-MOM3-OE-E; PDF page: 104', 5),
  (N'NABH6-MOM3-OE-F', N'MOM.3', N'MOM.3.f', N'MOM.3 (f)', N'The list of emergency medications is defined and is stored uniformly. *', N'Commitment', N'NABH source id: NABH6-MOM3-OE-F; PDF page: 104', 6),
  (N'NABH6-MOM3-OE-G', N'MOM.3', N'MOM.3.g', N'MOM.3 (g)', N'Emergency medications are available all the time and are replenished promptly when used.', N'Core', N'NABH source id: NABH6-MOM3-OE-G; PDF page: 104', 7),
  (N'NABH6-MOM4-OE-A', N'MOM.4', N'MOM.4.a', N'MOM.4 (a)', N'Medication prescription is in consonance with good practices / guidelines for rational prescription of medications. *', N'Commitment', N'NABH source id: NABH6-MOM4-OE-A; PDF page: 105', 1),
  (N'NABH6-MOM4-OE-B', N'MOM.4', N'MOM.4.b', N'MOM.4 (b)', N'The organisation adheres to the determined minimum requirements of a prescription. *', N'Core', N'NABH source id: NABH6-MOM4-OE-B; PDF page: 105', 2),
  (N'NABH6-MOM4-OE-C', N'MOM.4', N'MOM.4.c', N'MOM.4 (c)', N'Drug allergies and previous adverse drug reactions are ascertained before prescribing.', N'Commitment', N'NABH source id: NABH6-MOM4-OE-C; PDF page: 105', 3),
  (N'NABH6-MOM4-OE-D', N'MOM.4', N'MOM.4.d', N'MOM.4 (d)', N'The organisation has a mechanism to assist the clinician in prescribing appropriate medication.', N'Excellence', N'NABH source id: NABH6-MOM4-OE-D; PDF page: 105', 4),
  (N'NABH6-MOM4-OE-E', N'MOM.4', N'MOM.4.e', N'MOM.4 (e)', N'Reconciliation of medications occurs at transition points of patient care.', N'Core', N'NABH source id: NABH6-MOM4-OE-E; PDF page: 105', 5),
  (N'NABH6-MOM4-OE-F', N'MOM.4', N'MOM.4.f', N'MOM.4 (f)', N'Verbal orders are implemented by ensuring safe medication management practices. *', N'Core', N'NABH source id: NABH6-MOM4-OE-F; PDF page: 105', 6),
  (N'NABH6-MOM4-OE-G', N'MOM.4', N'MOM.4.g', N'MOM.4 (g)', N'Audit of medication orders / prescription is carried out to check for safe and rational prescription of medications.', N'Achievement', N'NABH source id: NABH6-MOM4-OE-G; PDF page: 105', 7),
  (N'NABH6-MOM4-OE-H', N'MOM.4', N'MOM.4.h', N'MOM.4 (h)', N'Corrective and / or preventive action(s) is taken based on the audit, where appropriate.', N'Achievement', N'NABH source id: NABH6-MOM4-OE-H; PDF page: 105', 8),
  (N'NABH6-MOM5-OE-A', N'MOM.5', N'MOM.5.a', N'MOM.5 (a)', N'The organisation ensures that only authorised personnel write orders. *', N'Commitment', N'NABH source id: NABH6-MOM5-OE-A; PDF page: 105', 1),
  (N'NABH6-MOM5-OE-B', N'MOM.5', N'MOM.5.b', N'MOM.5 (b)', N'Medication orders are written in a uniform location in the medical records, which also include the patient’s name and unique identification number.', N'Commitment', N'NABH source id: NABH6-MOM5-OE-B; PDF page: 105', 2),
  (N'NABH6-MOM5-OE-C', N'MOM.5', N'MOM.5.c', N'MOM.5 (c)', N'Medication orders are legible, dated, timed and signed.', N'Commitment', N'NABH source id: NABH6-MOM5-OE-C; PDF page: 105', 3),
  (N'NABH6-MOM5-OE-D', N'MOM.5', N'MOM.5.d', N'MOM.5 (d)', N'Medication orders contain the name of the medicine, route of administration, strength to be administered and frequency / time of administration.', N'Commitment', N'NABH source id: NABH6-MOM5-OE-D; PDF page: 105', 4),
  (N'NABH6-MOM6-OE-A', N'MOM.6', N'MOM.6.a', N'MOM.6 (a)', N'Dispensing of medications is done safely. *', N'Commitment', N'NABH source id: NABH6-MOM6-OE-A; PDF page: 106', 1),
  (N'NABH6-MOM6-OE-B', N'MOM.6', N'MOM.6.b', N'MOM.6 (b)', N'Medication recalls are handled effectively. *', N'Commitment', N'NABH source id: NABH6-MOM6-OE-B; PDF page: 106', 2),
  (N'NABH6-MOM6-OE-C', N'MOM.6', N'MOM.6.c', N'MOM.6 (c)', N'Near-expiry medications are handled effectively. *', N'Commitment', N'NABH source id: NABH6-MOM6-OE-C; PDF page: 106', 3),
  (N'NABH6-MOM6-OE-D', N'MOM.6', N'MOM.6.d', N'MOM.6 (d)', N'Dispensed medications are labelled. *', N'Core', N'NABH source id: NABH6-MOM6-OE-D; PDF page: 106', 4),
  (N'NABH6-MOM6-OE-E', N'MOM.6', N'MOM.6.e', N'MOM.6 (e)', N'High-risk medication orders are verified before dispensing.', N'Core', N'NABH source id: NABH6-MOM6-OE-E; PDF page: 106', 5),
  (N'NABH6-MOM6-OE-F', N'MOM.6', N'MOM.6.f', N'MOM.6 (f)', N'Return of medications to the pharmacy is addressed. *', N'Commitment', N'NABH source id: NABH6-MOM6-OE-F; PDF page: 106', 6),
  (N'NABH6-MOM7-OE-A', N'MOM.7', N'MOM.7.a', N'MOM.7 (a)', N'Medications are administered by those who are permitted by law to do so.', N'Commitment', N'NABH source id: NABH6-MOM7-OE-A; PDF page: 106', 1),
  (N'NABH6-MOM7-OE-B', N'MOM.7', N'MOM.7.b', N'MOM.7 (b)', N'Prepared medication is labelled before preparation of a second drug.', N'Commitment', N'NABH source id: NABH6-MOM7-OE-B; PDF page: 106', 2),
  (N'NABH6-MOM7-OE-C', N'MOM.7', N'MOM.7.c', N'MOM.7 (c)', N'The patient is identified before administration.', N'Commitment', N'NABH source id: NABH6-MOM7-OE-C; PDF page: 106', 3),
  (N'NABH6-MOM7-OE-D', N'MOM.7', N'MOM.7.d', N'MOM.7 (d)', N'Medication is verified from the medication order and physically inspected before administration.', N'Core', N'NABH source id: NABH6-MOM7-OE-D; PDF page: 106', 4),
  (N'NABH6-MOM7-OE-E', N'MOM.7', N'MOM.7.e', N'MOM.7 (e)', N'Strength is verified from the order before administration.', N'Commitment', N'NABH source id: NABH6-MOM7-OE-E; PDF page: 106', 5),
  (N'NABH6-MOM7-OE-F', N'MOM.7', N'MOM.7.f', N'MOM.7 (f)', N'The route is verified from the order before administration.', N'Commitment', N'NABH source id: NABH6-MOM7-OE-F; PDF page: 106', 6),
  (N'NABH6-MOM7-OE-G', N'MOM.7', N'MOM.7.g', N'MOM.7 (g)', N'Timing is verified from the order before administration.', N'Commitment', N'NABH source id: NABH6-MOM7-OE-G; PDF page: 106', 7),
  (N'NABH6-MOM7-OE-H', N'MOM.7', N'MOM.7.h', N'MOM.7 (h)', N'Measures to avoid catheter and tubing mis-connections during medication administration are implemented. *', N'Core', N'NABH source id: NABH6-MOM7-OE-H; PDF page: 106', 8),
  (N'NABH6-MOM7-OE-I', N'MOM.7', N'MOM.7.i', N'MOM.7 (i)', N'Medication administration is documented.', N'Commitment', N'NABH source id: NABH6-MOM7-OE-I; PDF page: 106', 9),
  (N'NABH6-MOM7-OE-J', N'MOM.7', N'MOM.7.j', N'MOM.7 (j)', N'Measures to govern patient’s self-administration of medications are implemented. *', N'Commitment', N'NABH source id: NABH6-MOM7-OE-J; PDF page: 106', 10),
  (N'NABH6-MOM7-OE-K', N'MOM.7', N'MOM.7.k', N'MOM.7 (k)', N'Measures to govern patient’s medications brought from outside the organisation shall be implemented. *', N'Commitment', N'NABH source id: NABH6-MOM7-OE-K; PDF page: 106', 11),
  (N'NABH6-MOM8-OE-A', N'MOM.8', N'MOM.8.a', N'MOM.8 (a)', N'Patients shall be monitored after medication administration. *', N'Commitment', N'NABH source id: NABH6-MOM8-OE-A; PDF page: 107', 1),
  (N'NABH6-MOM8-OE-B', N'MOM.8', N'MOM.8.b', N'MOM.8 (b)', N'Medications shall be changed based on the monitoring where appropriate.', N'Commitment', N'NABH source id: NABH6-MOM8-OE-B; PDF page: 107', 2),
  (N'NABH6-MOM8-OE-C', N'MOM.8', N'MOM.8.c', N'MOM.8 (c)', N'The organisation shall capture near misses, medication errors and adverse drug reactions. *', N'Core', N'NABH source id: NABH6-MOM8-OE-C; PDF page: 107', 3),
  (N'NABH6-MOM8-OE-D', N'MOM.8', N'MOM.8.d', N'MOM.8 (d)', N'Near misses, medication errors and adverse drug reactions shall be reported within a specified time frame. *', N'Commitment', N'NABH source id: NABH6-MOM8-OE-D; PDF page: 107', 4),
  (N'NABH6-MOM8-OE-E', N'MOM.8', N'MOM.8.e', N'MOM.8 (e)', N'Near misses, medication errors and adverse drug reactions are collected and analysed.', N'Commitment', N'NABH source id: NABH6-MOM8-OE-E; PDF page: 107', 5),
  (N'NABH6-MOM8-OE-F', N'MOM.8', N'MOM.8.f', N'MOM.8 (f)', N'Corrective and / or preventive action(s) are taken based on the analysis.', N'Commitment', N'NABH source id: NABH6-MOM8-OE-F; PDF page: 107', 6),
  (N'NABH6-MOM9-OE-A', N'MOM.9', N'MOM.9.a', N'MOM.9 (a)', N'Narcotic drugs and psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals are used safely. *', N'Commitment', N'NABH source id: NABH6-MOM9-OE-A; PDF page: 108', 1),
  (N'NABH6-MOM9-OE-B', N'MOM.9', N'MOM.9.b', N'MOM.9 (b)', N'Narcotic drugs and psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals are prescribed by appropriate caregivers.', N'Commitment', N'NABH source id: NABH6-MOM9-OE-B; PDF page: 108', 2),
  (N'NABH6-MOM9-OE-C', N'MOM.9', N'MOM.9.c', N'MOM.9 (c)', N'Narcotic drugs and psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals drugs shall be stored securely.', N'Commitment', N'NABH source id: NABH6-MOM9-OE-C; PDF page: 108', 3),
  (N'NABH6-MOM9-OE-D', N'MOM.9', N'MOM.9.d', N'MOM.9 (d)', N'Chemotherapy and radio-pharmaceuticals shall be prepared properly and safely and administered by qualified personnel.', N'Commitment', N'NABH source id: NABH6-MOM9-OE-D; PDF page: 108', 4),
  (N'NABH6-MOM9-OE-E', N'MOM.9', N'MOM.9.e', N'MOM.9 (e)', N'A proper record shall be kept of the usage, administration and disposal of narcotic drugs and psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals.', N'Commitment', N'NABH source id: NABH6-MOM9-OE-E; PDF page: 108', 5),
  (N'NABH6-PRE1-OE-A', N'PRE.1', N'PRE.1.a', N'PRE.1 (a)', N'Patient and family rights and responsibilities are documented, displayed, and they are made aware of the same. *', N'Commitment', N'NABH source id: NABH6-PRE1-OE-A; PDF page: 103', 1),
  (N'NABH6-PRE1-OE-B', N'PRE.1', N'PRE.1.b', N'PRE.1 (b)', N'Patient and family rights and responsibilities are actively promoted. *', N'Achievement', N'NABH source id: NABH6-PRE1-OE-B; PDF page: 103', 2),
  (N'NABH6-PRE1-OE-C', N'PRE.1', N'PRE.1.c', N'PRE.1 (c)', N'The organisation protects patient and family rights.', N'Core', N'NABH source id: NABH6-PRE1-OE-C; PDF page: 103', 3),
  (N'NABH6-PRE1-OE-D', N'PRE.1', N'PRE.1.d', N'PRE.1 (d)', N'The organisation has a mechanism to report a violation of patient and family rights.', N'Core', N'NABH source id: NABH6-PRE1-OE-D; PDF page: 103', 4),
  (N'NABH6-PRE1-OE-E', N'PRE.1', N'PRE.1.e', N'PRE.1 (e)', N'Violation of patient and family rights are monitored, analysed, and corrective / preventive action taken by the top leadership of the organisation.', N'Core', N'NABH source id: NABH6-PRE1-OE-E; PDF page: 103', 5),
  (N'NABH6-PRE2-OE-A', N'PRE.2', N'PRE.2.a', N'PRE.2 (a)', N'Patients and family rights include respecting values and beliefs, any special preferences, cultural needs, and responding to requests for spiritual needs.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-A; PDF page: 103', 1),
  (N'NABH6-PRE2-OE-B', N'PRE.2', N'PRE.2.b', N'PRE.2 (b)', N'Patient and family rights include respect for personal dignity and privacy during examination, procedures and treatment.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-B; PDF page: 103', 2),
  (N'NABH6-PRE2-OE-C', N'PRE.2', N'PRE.2.c', N'PRE.2 (c)', N'Patient and family rights include protection from neglect or abuse.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-C; PDF page: 103', 3),
  (N'NABH6-PRE2-OE-D', N'PRE.2', N'PRE.2.d', N'PRE.2 (d)', N'Patient and family rights include treating patient information as confidential.', N'Core', N'NABH source id: NABH6-PRE2-OE-D; PDF page: 103', 4),
  (N'NABH6-PRE2-OE-E', N'PRE.2', N'PRE.2.e', N'PRE.2 (e)', N'Patient and family rights include the refusal of treatment.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-E; PDF page: 104', 5),
  (N'NABH6-PRE2-OE-F', N'PRE.2', N'PRE.2.f', N'PRE.2 (f)', N'Patient and family rights include a right to seek an additional opinion regarding clinical care.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-F; PDF page: 104', 6),
  (N'NABH6-PRE2-OE-G', N'PRE.2', N'PRE.2.g', N'PRE.2 (g)', N'Patient and family rights include informed consent before the transfusion of blood and blood components, anaesthesia, surgery, initiation of any research protocol and any other invasive / high-risk procedures / treatment.', N'Core', N'NABH source id: NABH6-PRE2-OE-G; PDF page: 104', 7),
  (N'NABH6-PRE2-OE-H', N'PRE.2', N'PRE.2.h', N'PRE.2 (h)', N'Patient and family rights include a right to complain and information on how to voice a complaint.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-H; PDF page: 104', 8),
  (N'NABH6-PRE2-OE-I', N'PRE.2', N'PRE.2.i', N'PRE.2 (i)', N'Patient and family rights include information on the expected cost of the treatment.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-I; PDF page: 104', 9),
  (N'NABH6-PRE2-OE-J', N'PRE.2', N'PRE.2.j', N'PRE.2 (j)', N'Patient and family rights include access to their clinical records.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-J; PDF page: 104', 10),
  (N'NABH6-PRE2-OE-K', N'PRE.2', N'PRE.2.k', N'PRE.2 (k)', N'Patient and family rights include information on the name of the treating doctor, care plan, progress and information on their health care needs.', N'Commitment', N'NABH source id: NABH6-PRE2-OE-K; PDF page: 104', 11),
  (N'NABH6-PRE2-OE-L', N'PRE.2', N'PRE.2.l', N'PRE.2 (l)', N'Patient rights include determining what information regarding their care would be provided to self and family.', N'Achievement', N'NABH source id: NABH6-PRE2-OE-L; PDF page: 104', 12),
  (N'NABH6-PRE3-OE-A', N'PRE.3', N'PRE.3.a', N'PRE.3 (a)', N'The patient and / or family members are explained about the proposed care (including the risks, benefits, alternatives), expected results and possible complications.', N'Core', N'NABH source id: NABH6-PRE3-OE-A; PDF page: 104', 1),
  (N'NABH6-PRE3-OE-B', N'PRE.3', N'PRE.3.b', N'PRE.3 (b)', N'The care plan is prepared and modified in consultation with the patient and / or family members.', N'Achievement', N'NABH source id: NABH6-PRE3-OE-B; PDF page: 104', 2),
  (N'NABH6-PRE3-OE-C', N'PRE.3', N'PRE.3.c', N'PRE.3 (c)', N'The patient and/or family members are informed about the results of diagnostic tests and the diagnosis.', N'Commitment', N'NABH source id: NABH6-PRE3-OE-C; PDF page: 104', 3),
  (N'NABH6-PRE3-OE-D', N'PRE.3', N'PRE.3.d', N'PRE.3 (d)', N'The patient and/or family members are explained about any change in the patient’s condition in a timely manner.', N'Commitment', N'NABH source id: NABH6-PRE3-OE-D; PDF page: 104', 4),
  (N'NABH6-PRE3-OE-E', N'PRE.3', N'PRE.3.e', N'PRE.3 (e)', N'The patient and/or family members are provided multi-disciplinary counselling when appropriate.', N'Achievement', N'NABH source id: NABH6-PRE3-OE-E; PDF page: 104', 5),
  (N'NABH6-PRE4-OE-A', N'PRE.4', N'PRE.4.a', N'PRE.4 (a)', N'The organisation obtains informed consent from the patient or family for situations where informed consent is required. *', N'Core', N'NABH source id: NABH6-PRE4-OE-A; PDF page: 105', 1),
  (N'NABH6-PRE4-OE-B', N'PRE.4', N'PRE.4.b', N'PRE.4 (b)', N'Informed consent process adheres to statutory norms.', N'Commitment', N'NABH source id: NABH6-PRE4-OE-B; PDF page: 105', 2),
  (N'NABH6-PRE4-OE-C', N'PRE.4', N'PRE.4.c', N'PRE.4 (c)', N'Informed consent includes information regarding the procedure; it’s risks, benefits, alternatives and as to who will perform the procedure in a language that they can understand.', N'Core', N'NABH source id: NABH6-PRE4-OE-C; PDF page: 105', 3),
  (N'NABH6-PRE4-OE-D', N'PRE.4', N'PRE.4.d', N'PRE.4 (d)', N'The organisation describes who can give consent when a patient is incapable of independent decision making and implements the same. *', N'Commitment', N'NABH source id: NABH6-PRE4-OE-D; PDF page: 105', 4),
  (N'NABH6-PRE4-OE-E', N'PRE.4', N'PRE.4.e', N'PRE.4 (e)', N'Informed consent is taken by the person performing the procedure.', N'Core', N'NABH source id: NABH6-PRE4-OE-E; PDF page: 105', 5),
  (N'NABH6-PRE5-OE-A', N'PRE.5', N'PRE.5.a', N'PRE.5 (a)', N'Patient and / or family are educated in a language and format that they can understand.', N'Core', N'NABH source id: NABH6-PRE5-OE-A; PDF page: 105', 1),
  (N'NABH6-PRE5-OE-B', N'PRE.5', N'PRE.5.b', N'PRE.5 (b)', N'Patient and / or family are educated about the safe and effective use of medication and the potential side effects of the medication, when appropriate.', N'Commitment', N'NABH source id: NABH6-PRE5-OE-B; PDF page: 105', 2),
  (N'NABH6-PRE5-OE-C', N'PRE.5', N'PRE.5.c', N'PRE.5 (c)', N'Patient and / or family are educated about food-drug interaction.', N'Commitment', N'NABH source id: NABH6-PRE5-OE-C; PDF page: 105', 3),
  (N'NABH6-PRE5-OE-D', N'PRE.5', N'PRE.5.d', N'PRE.5 (d)', N'Patient and / or family are educated about diet and nutrition.', N'Commitment', N'NABH source id: NABH6-PRE5-OE-D; PDF page: 106', 4),
  (N'NABH6-PRE5-OE-E', N'PRE.5', N'PRE.5.e', N'PRE.5 (e)', N'Patient and / or family are educated about immunisations.', N'Commitment', N'NABH source id: NABH6-PRE5-OE-E; PDF page: 106', 5),
  (N'NABH6-PRE5-OE-F', N'PRE.5', N'PRE.5.f', N'PRE.5 (f)', N'Patient and /or family are educated on various pain management techniques, when appropriate.', N'Commitment', N'NABH source id: NABH6-PRE5-OE-F; PDF page: 106', 6),
  (N'NABH6-PRE5-OE-G', N'PRE.5', N'PRE.5.g', N'PRE.5 (g)', N'Patient and/or family are educated about their specific disease process, complications and prevention strategies.', N'Commitment', N'NABH source id: NABH6-PRE5-OE-G; PDF page: 106', 7),
  (N'NABH6-PRE5-OE-H', N'PRE.5', N'PRE.5.h', N'PRE.5 (h)', N'Patient and/or family are educated about preventing healthcare associated infections.', N'Commitment', N'NABH source id: NABH6-PRE5-OE-H; PDF page: 106', 8),
  (N'NABH6-PRE5-OE-I', N'PRE.5', N'PRE.5.i', N'PRE.5 (i)', N'The patients and/or family members’ special educational needs are identified and addressed.', N'Achievement', N'NABH source id: NABH6-PRE5-OE-I; PDF page: 106', 9),
  (N'NABH6-PRE5-OE-J', N'PRE.5', N'PRE.5.j', N'PRE.5 (j)', N'The organisation has a mechanism to promote patient engagement to enhance clinical outcomes, safety and quality.', N'Excellence', N'NABH source id: NABH6-PRE5-OE-J; PDF page: 106', 10),
  (N'NABH6-PRE6-OE-A', N'PRE.6', N'PRE.6.a', N'PRE.6 (a)', N'The patient and / or family members are made aware of the pricing policy in different settings (out-patient, emergency, ICU and in-patient).', N'Core', N'NABH source id: NABH6-PRE6-OE-A; PDF page: 106', 1),
  (N'NABH6-PRE6-OE-B', N'PRE.6', N'PRE.6.b', N'PRE.6 (b)', N'The relevant tariff list is available to patients.', N'Commitment', N'NABH source id: NABH6-PRE6-OE-B; PDF page: 106', 2),
  (N'NABH6-PRE6-OE-C', N'PRE.6', N'PRE.6.c', N'PRE.6 (c)', N'The patient and/or family members are explained about the expected costs.', N'Commitment', N'NABH source id: NABH6-PRE6-OE-C; PDF page: 106', 3),
  (N'NABH6-PRE6-OE-D', N'PRE.6', N'PRE.6.d', N'PRE.6 (d)', N'Patient and/or family are informed about the financial implications when there is a change in the care plan.', N'Commitment', N'NABH source id: NABH6-PRE6-OE-D; PDF page: 106', 4),
  (N'NABH6-PRE7-OE-A', N'PRE.7', N'PRE.7.a', N'PRE.7 (a)', N'The organisation has a mechanism to capture feedback from patients, which includes patient satisfaction.', N'Commitment', N'NABH source id: NABH6-PRE7-OE-A; PDF page: 107', 1),
  (N'NABH6-PRE7-OE-B', N'PRE.7', N'PRE.7.b', N'PRE.7 (b)', N'The organisation has a mechanism to capture the patient experience.', N'Achievement', N'NABH source id: NABH6-PRE7-OE-B; PDF page: 107', 2),
  (N'NABH6-PRE7-OE-C', N'PRE.7', N'PRE.7.c', N'PRE.7 (c)', N'The organisation redress patient complaints as per the defined mechanism. *', N'Core', N'NABH source id: NABH6-PRE7-OE-C; PDF page: 107', 3),
  (N'NABH6-PRE7-OE-D', N'PRE.7', N'PRE.7.d', N'PRE.7 (d)', N'Patient and / or family members are made aware of the procedure for giving feedback and / or lodging complaints.', N'Commitment', N'NABH source id: NABH6-PRE7-OE-D; PDF page: 107', 4),
  (N'NABH6-PRE7-OE-E', N'PRE.7', N'PRE.7.e', N'PRE.7 (e)', N'Feedback and complaints are reviewed and / or analysed within a defined time frame.', N'Commitment', N'NABH source id: NABH6-PRE7-OE-E; PDF page: 107', 5),
  (N'NABH6-PRE7-OE-F', N'PRE.7', N'PRE.7.f', N'PRE.7 (f)', N'Corrective and / or preventive action(s) are taken based on the analysis where appropriate.', N'Commitment', N'NABH source id: NABH6-PRE7-OE-F; PDF page: 107', 6),
  (N'NABH6-PRE8-OE-A', N'PRE.8', N'PRE.8.a', N'PRE.8 (a)', N'Communication with the patients and / or families is done effectively. *', N'Commitment', N'NABH source id: NABH6-PRE8-OE-A; PDF page: 107', 1),
  (N'NABH6-PRE8-OE-B', N'PRE.8', N'PRE.8.b', N'PRE.8 (b)', N'The organisation shall identify special situations where enhanced communication with patients and / or families would be required. *', N'Commitment', N'NABH source id: NABH6-PRE8-OE-B; PDF page: 107', 2),
  (N'NABH6-PRE8-OE-C', N'PRE.8', N'PRE.8.c', N'PRE.8 (c)', N'Enhanced communication with the patients and/or families is done effectively. *', N'Commitment', N'NABH source id: NABH6-PRE8-OE-C; PDF page: 107', 3),
  (N'NABH6-PRE8-OE-D', N'PRE.8', N'PRE.8.d', N'PRE.8 (d)', N'The organisation ensures that there is no unacceptable communication.', N'Commitment', N'NABH source id: NABH6-PRE8-OE-D; PDF page: 107', 4),
  (N'NABH6-PRE8-OE-E', N'PRE.8', N'PRE.8.e', N'PRE.8 (e)', N'The organisation has a system to monitor and review the implementation of effective communication.', N'Achievement', N'NABH source id: NABH6-PRE8-OE-E; PDF page: 107', 5),
  (N'NABH6-PSQ1-OE-A', N'PSQ.1', N'PSQ.1.a', N'PSQ.1 (a)', N'The patient safety programme is developed, implemented and maintained by a multi-disciplinary safety committee.*', N'Core', N'NABH source id: NABH6-PSQ1-OE-A; PDF page: 132', 1),
  (N'NABH6-PSQ1-OE-B', N'PSQ.1', N'PSQ.1.b', N'PSQ.1 (b)', N'The patient safety programme is comprehensive and covers all the major elements related to patient safety.', N'Commitment', N'NABH source id: NABH6-PSQ1-OE-B; PDF page: 132', 2),
  (N'NABH6-PSQ1-OE-C', N'PSQ.1', N'PSQ.1.c', N'PSQ.1 (c)', N'The programme covers incidents ranging from “no harm” to “sentinel events”.', N'Commitment', N'NABH source id: NABH6-PSQ1-OE-C; PDF page: 132', 3),
  (N'NABH6-PSQ1-OE-D', N'PSQ.1', N'PSQ.1.d', N'PSQ.1 (d)', N'Designated patient safety officer(s) coordinates implementation of the patient safety programme.', N'Commitment', N'NABH source id: NABH6-PSQ1-OE-D; PDF page: 132', 4),
  (N'NABH6-PSQ1-OE-E', N'PSQ.1', N'PSQ.1.e', N'PSQ.1 (e)', N'The organisation performs proactive analysis of patient safety risks and makes improvements accordingly.', N'Commitment', N'NABH source id: NABH6-PSQ1-OE-E; PDF page: 132', 5),
  (N'NABH6-PSQ1-OE-F', N'PSQ.1', N'PSQ.1.f', N'PSQ.1 (f)', N'The patient safety programme is reviewed and updated at least once a year.', N'Commitment', N'NABH source id: NABH6-PSQ1-OE-F; PDF page: 132', 6),
  (N'NABH6-PSQ1-OE-G', N'PSQ.1', N'PSQ.1.g', N'PSQ.1 (g)', N'The organisation adapts and implements national / international patient- safety goals / solutions / framework.', N'Core', N'NABH source id: NABH6-PSQ1-OE-G; PDF page: 132', 7),
  (N'NABH6-PSQ2-OE-A', N'PSQ.2', N'PSQ.2.a', N'PSQ.2 (a)', N'The quality improvement programme is developed, implemented and maintained by a multi-disciplinary committee.*', N'Core', N'NABH source id: NABH6-PSQ2-OE-A; PDF page: 132', 1),
  (N'NABH6-PSQ2-OE-B', N'PSQ.2', N'PSQ.2.b', N'PSQ.2 (b)', N'The quality improvement programme is comprehensive and covers all the major elements related to quality assurance.*', N'Commitment', N'NABH source id: NABH6-PSQ2-OE-B; PDF page: 132', 2),
  (N'NABH6-PSQ2-OE-C', N'PSQ.2', N'PSQ.2.c', N'PSQ.2 (c)', N'The quality improvement programme improves process efficiency and effectiveness.', N'Excellence', N'NABH source id: NABH6-PSQ2-OE-C; PDF page: 132', 3),
  (N'NABH6-PSQ2-OE-D', N'PSQ.2', N'PSQ.2.d', N'PSQ.2 (d)', N'The quality improvement programme focuses on appropriateness of clinical care.', N'Excellence', N'NABH source id: NABH6-PSQ2-OE-D; PDF page: 132', 4),
  (N'NABH6-PSQ2-OE-E', N'PSQ.2', N'PSQ.2.e', N'PSQ.2 (e)', N'There is a designated individual for coordinating and implementing the quality improvement programme.*', N'Commitment', N'NABH source id: NABH6-PSQ2-OE-E; PDF page: 132', 5),
  (N'NABH6-PSQ2-OE-F', N'PSQ.2', N'PSQ.2.f', N'PSQ.2 (f)', N'The quality improvement programme identifies opportunities for improvement based on the review at pre-defined intervals.*', N'Commitment', N'NABH source id: NABH6-PSQ2-OE-F; PDF page: 132', 6),
  (N'NABH6-PSQ2-OE-G', N'PSQ.2', N'PSQ.2.g', N'PSQ.2 (g)', N'The quality improvement programme is reviewed and updated at least once a year.', N'Commitment', N'NABH source id: NABH6-PSQ2-OE-G; PDF page: 132', 7),
  (N'NABH6-PSQ2-OE-H', N'PSQ.2', N'PSQ.2.h', N'PSQ.2 (h)', N'Audits are conducted at regular intervals as a means of continuous monitoring.*', N'Commitment', N'NABH source id: NABH6-PSQ2-OE-H; PDF page: 132', 8),
  (N'NABH6-PSQ2-OE-I', N'PSQ.2', N'PSQ.2.i', N'PSQ.2 (i)', N'There is an established process in the organisation to monitor and improve the quality of nursing care.*', N'Core', N'NABH source id: NABH6-PSQ2-OE-I; PDF page: 132', 9),
  (N'NABH6-PSQ3-OE-A', N'PSQ.3', N'PSQ.3.a', N'PSQ.3 (a)', N'The organisation identifies and monitors key indicators to oversee the clinical structures, processes and outcomes.', N'Commitment', N'NABH source id: NABH6-PSQ3-OE-A; PDF page: 133', 1),
  (N'NABH6-PSQ3-OE-B', N'PSQ.3', N'PSQ.3.b', N'PSQ.3 (b)', N'The organisation identifies and monitors the key indicators to oversee infection prevention and control activities.', N'Core', N'NABH source id: NABH6-PSQ3-OE-B; PDF page: 133', 2),
  (N'NABH6-PSQ3-OE-C', N'PSQ.3', N'PSQ.3.c', N'PSQ.3 (c)', N'The organisation identifies and monitors key indicators to oversee the managerial structures, processes and outcomes.', N'Commitment', N'NABH source id: NABH6-PSQ3-OE-C; PDF page: 133', 3),
  (N'NABH6-PSQ3-OE-D', N'PSQ.3', N'PSQ.3.d', N'PSQ.3 (d)', N'The organisation identifies and monitors key indicators to oversee patient safety activities.', N'Core', N'NABH source id: NABH6-PSQ3-OE-D; PDF page: 133', 4),
  (N'NABH6-PSQ3-OE-E', N'PSQ.3', N'PSQ.3.e', N'PSQ.3 (e)', N'Verification of data is done regularly by the quality team.', N'Commitment', N'NABH source id: NABH6-PSQ3-OE-E; PDF page: 133', 5);
INSERT #stmt(src_id, std_ref, stmt_ref, stmt_title, stmt_text, classification, remarks, display_order) VALUES
  (N'NABH6-PSQ3-OE-F', N'PSQ.3', N'PSQ.3.f', N'PSQ.3 (f)', N'There is a mechanism for analysis of data which results in identifying opportunities for improvement.', N'Commitment', N'NABH source id: NABH6-PSQ3-OE-F; PDF page: 133', 6),
  (N'NABH6-PSQ3-OE-G', N'PSQ.3', N'PSQ.3.g', N'PSQ.3 (g)', N'The improvements are implemented and evaluated.', N'Commitment', N'NABH source id: NABH6-PSQ3-OE-G; PDF page: 133', 7),
  (N'NABH6-PSQ3-OE-H', N'PSQ.3', N'PSQ.3.h', N'PSQ.3 (h)', N'Feedback about care and service is communicated to staff.', N'Achievement', N'NABH source id: NABH6-PSQ3-OE-H; PDF page: 133', 8),
  (N'NABH6-PSQ4-OE-A', N'PSQ.4', N'PSQ.4.a', N'PSQ.4 (a)', N'The organisation undertakes quality improvement projects.', N'Core', N'NABH source id: NABH6-PSQ4-OE-A; PDF page: 134', 1),
  (N'NABH6-PSQ4-OE-B', N'PSQ.4', N'PSQ.4.b', N'PSQ.4 (b)', N'The Quality improvement projects shall include improvements in patient care delivery and hospital operations which will have an impact on cost and efficiency.', N'Achievement', N'NABH source id: NABH6-PSQ4-OE-B; PDF page: 134', 2),
  (N'NABH6-PSQ4-OE-C', N'PSQ.4', N'PSQ.4.c', N'PSQ.4 (c)', N'The organisation uses appropriate analytical managerial and statistical tools for its quality improvement activities.', N'Commitment', N'NABH source id: NABH6-PSQ4-OE-C; PDF page: 134', 3),
  (N'NABH6-PSQ4-OE-D', N'PSQ.4', N'PSQ.4.d', N'PSQ.4 (d)', N'The organisation has a mechanism to capture patient reported outcome measures.', N'Achievement', N'NABH source id: NABH6-PSQ4-OE-D; PDF page: 134', 4),
  (N'NABH6-PSQ5-OE-A', N'PSQ.5', N'PSQ.5.a', N'PSQ.5 (a)', N'Clinical audits are performed to improve the quality of patient care.', N'Commitment', N'NABH source id: NABH6-PSQ5-OE-A; PDF page: 134', 1),
  (N'NABH6-PSQ5-OE-B', N'PSQ.5', N'PSQ.5.b', N'PSQ.5 (b)', N'The parameters to be audited are defined by the organisation.', N'Commitment', N'NABH source id: NABH6-PSQ5-OE-B; PDF page: 134', 2),
  (N'NABH6-PSQ5-OE-C', N'PSQ.5', N'PSQ.5.c', N'PSQ.5 (c)', N'Medical and nursing staff participate in clinical audit.', N'Achievement', N'NABH source id: NABH6-PSQ5-OE-C; PDF page: 134', 3),
  (N'NABH6-PSQ5-OE-D', N'PSQ.5', N'PSQ.5.d', N'PSQ.5 (d)', N'Patient and staff anonymity are maintained.', N'Commitment', N'NABH source id: NABH6-PSQ5-OE-D; PDF page: 134', 4),
  (N'NABH6-PSQ5-OE-E', N'PSQ.5', N'PSQ.5.e', N'PSQ.5 (e)', N'Clinical audits are documented.', N'Commitment', N'NABH source id: NABH6-PSQ5-OE-E; PDF page: 134', 5),
  (N'NABH6-PSQ5-OE-F', N'PSQ.5', N'PSQ.5.f', N'PSQ.5 (f)', N'Remedial measures are implemented.', N'Commitment', N'NABH source id: NABH6-PSQ5-OE-F; PDF page: 134', 6),
  (N'NABH6-PSQ6-OE-A', N'PSQ.6', N'PSQ.6.a', N'PSQ.6 (a)', N'The management creates a culture of safety.', N'Achievement', N'NABH source id: NABH6-PSQ6-OE-A; PDF page: 135', 1),
  (N'NABH6-PSQ6-OE-B', N'PSQ.6', N'PSQ.6.b', N'PSQ.6 (b)', N'The leaders at all levels in the organisation are aware of the intent of the patient safety and quality improvement programme and the approach to its implementation.', N'Commitment', N'NABH source id: NABH6-PSQ6-OE-B; PDF page: 135', 2),
  (N'NABH6-PSQ6-OE-C', N'PSQ.6', N'PSQ.6.c', N'PSQ.6 (c)', N'Departmental leaders are involved in patient safety and quality improvement.', N'Commitment', N'NABH source id: NABH6-PSQ6-OE-C; PDF page: 135', 3),
  (N'NABH6-PSQ6-OE-D', N'PSQ.6', N'PSQ.6.d', N'PSQ.6 (d)', N'Organisation earmarks adequate funds from its annual budget in this regard.', N'Commitment', N'NABH source id: NABH6-PSQ6-OE-D; PDF page: 135', 4),
  (N'NABH6-PSQ6-OE-E', N'PSQ.6', N'PSQ.6.e', N'PSQ.6 (e)', N'The management identifies organisational performance improvement targets.', N'Achievement', N'NABH source id: NABH6-PSQ6-OE-E; PDF page: 135', 5),
  (N'NABH6-PSQ6-OE-F', N'PSQ.6', N'PSQ.6.f', N'PSQ.6 (f)', N'The management uses the feedback obtained from the work force to improve patient safety and quality improvement programme.', N'Excellence', N'NABH source id: NABH6-PSQ6-OE-F; PDF page: 135', 6),
  (N'NABH6-PSQ7-OE-A', N'PSQ.7', N'PSQ.7.a', N'PSQ.7 (a)', N'The organisation implements an incident management system.*', N'Core', N'NABH source id: NABH6-PSQ7-OE-A; PDF page: 135', 1),
  (N'NABH6-PSQ7-OE-B', N'PSQ.7', N'PSQ.7.b', N'PSQ.7 (b)', N'The organisation has a mechanism to identify sentinel events.', N'Commitment', N'NABH source id: NABH6-PSQ7-OE-B; PDF page: 135', 2),
  (N'NABH6-PSQ7-OE-C', N'PSQ.7', N'PSQ.7.c', N'PSQ.7 (c)', N'The organisation has established processes for analysis of incidents.', N'Commitment', N'NABH source id: NABH6-PSQ7-OE-C; PDF page: 135', 3),
  (N'NABH6-PSQ7-OE-D', N'PSQ.7', N'PSQ.7.d', N'PSQ.7 (d)', N'Corrective and preventive actions are taken based on the findings of such analysis.', N'Commitment', N'NABH source id: NABH6-PSQ7-OE-D; PDF page: 135', 4),
  (N'NABH6-PSQ7-OE-E', N'PSQ.7', N'PSQ.7.e', N'PSQ.7 (e)', N'The organisation incorporates risks identified in the analysis of incidents into the risk management system.', N'Achievement', N'NABH source id: NABH6-PSQ7-OE-E; PDF page: 135', 5),
  (N'NABH6-PSQ7-OE-F', N'PSQ.7', N'PSQ.7.f', N'PSQ.7 (f)', N'The organisation shall have a process for informing various stakeholders in case of a near miss / adverse event / sentinel event.', N'Commitment', N'NABH source id: NABH6-PSQ7-OE-F; PDF page: 135', 6),
  (N'NABH6-ROM1-OE-A', N'ROM.1', N'ROM.1.a', N'ROM.1 (a)', N'Those responsible for governance are identified and their roles and responsibilities are defined and documented. *', N'Core', N'NABH source id: NABH6-ROM1-OE-A; PDF page: 145', 1),
  (N'NABH6-ROM1-OE-B', N'ROM.1', N'ROM.1.b', N'ROM.1 (b)', N'Those responsible for governance lay down the organisation’s vision, mission and values.*', N'Commitment', N'NABH source id: NABH6-ROM1-OE-B; PDF page: 145', 2),
  (N'NABH6-ROM1-OE-C', N'ROM.1', N'ROM.1.c', N'ROM.1 (c)', N'Those responsible for governance approve the documented strategic and operational plans and the organisation’s annual budget.*', N'Commitment', N'NABH source id: NABH6-ROM1-OE-C; PDF page: 145', 3),
  (N'NABH6-ROM1-OE-D', N'ROM.1', N'ROM.1.d', N'ROM.1 (d)', N'Those responsible for governance monitor and measure the performance of the organisation against the stated mission.', N'Commitment', N'NABH source id: NABH6-ROM1-OE-D; PDF page: 145', 4),
  (N'NABH6-ROM1-OE-E', N'ROM.1', N'ROM.1.e', N'ROM.1 (e)', N'Those responsible for governance appoint the senior leaders in the organisation.', N'Commitment', N'NABH source id: NABH6-ROM1-OE-E; PDF page: 145', 5),
  (N'NABH6-ROM1-OE-F', N'ROM.1', N'ROM.1.f', N'ROM.1 (f)', N'Those responsible for governance support safety initiatives, clinical governance framework and quality improvement plans.*', N'Commitment', N'NABH source id: NABH6-ROM1-OE-F; PDF page: 145', 6),
  (N'NABH6-ROM1-OE-G', N'ROM.1', N'ROM.1.g', N'ROM.1 (g)', N'Those responsible for governance shall develop clinical governance framework.', N'Commitment', N'NABH source id: NABH6-ROM1-OE-G; PDF page: 145', 7),
  (N'NABH6-ROM1-OE-H', N'ROM.1', N'ROM.1.h', N'ROM.1 (h)', N'Those responsible for governance support the ethical management framework of the organisation.', N'Achievement', N'NABH source id: NABH6-ROM1-OE-H; PDF page: 145', 8),
  (N'NABH6-ROM1-OE-I', N'ROM.1', N'ROM.1.i', N'ROM.1 (i)', N'Those responsible for governance inform the public of the quality and performance of services.', N'Commitment', N'NABH source id: NABH6-ROM1-OE-I; PDF page: 145', 9),
  (N'NABH6-ROM2-OE-A', N'ROM.2', N'ROM.2.a', N'ROM.2 (a)', N'The leaders establish the organisation’s ethical management framework. *', N'Core', N'NABH source id: NABH6-ROM2-OE-A; PDF page: 145', 1),
  (N'NABH6-ROM2-OE-B', N'ROM.2', N'ROM.2.b', N'ROM.2 (b)', N'The ethical management framework includes processes for managing issues with ethical implications, dilemmas and concerns.*', N'Commitment', N'NABH source id: NABH6-ROM2-OE-B; PDF page: 145', 2),
  (N'NABH6-ROM2-OE-C', N'ROM.2', N'ROM.2.c', N'ROM.2 (c)', N'The organisation discloses its ownership.', N'Commitment', N'NABH source id: NABH6-ROM2-OE-C; PDF page: 145', 3),
  (N'NABH6-ROM2-OE-D', N'ROM.2', N'ROM.2.d', N'ROM.2 (d)', N'The organisation honestly portrays its affiliations and accreditations.', N'Commitment', N'NABH source id: NABH6-ROM2-OE-D; PDF page: 145', 4),
  (N'NABH6-ROM3-OE-A', N'ROM.3', N'ROM.3.a', N'ROM.3 (a)', N'Those responsible for governance address the organisation’s sustainability programme in terms of Environment Social and Governance (ESG) responsibility.', N'Commitment', N'NABH source id: NABH6-ROM3-OE-A; PDF page: 146', 1),
  (N'NABH6-ROM3-OE-B', N'ROM.3', N'ROM.3.b', N'ROM.3 (b)', N'The organisation takes initiatives towards an energy-efficient and environmentally friendly hospital. *', N'Commitment', N'NABH source id: NABH6-ROM3-OE-B; PDF page: 146', 2),
  (N'NABH6-ROM3-OE-C', N'ROM.3', N'ROM.3.c', N'ROM.3 (c)', N'Those responsible for governance address the organisations social responsibility.', N'Commitment', N'NABH source id: NABH6-ROM3-OE-C; PDF page: 146', 3),
  (N'NABH6-ROM3-OE-D', N'ROM.3', N'ROM.3.d', N'ROM.3 (d)', N'Staff well-being is promoted.', N'Commitment', N'NABH source id: NABH6-ROM3-OE-D; PDF page: 146', 4),
  (N'NABH6-ROM3-OE-E', N'ROM.3', N'ROM.3.e', N'ROM.3 (e)', N'The organisation follows sustainable procurement practices.', N'Excellence', N'NABH source id: NABH6-ROM3-OE-E; PDF page: 146', 5),
  (N'NABH6-ROM3-OE-F', N'ROM.3', N'ROM.3.f', N'ROM.3 (f)', N'Hospitals shall encourage employees to use common / public transportation to reduce the environmental impact of commuting and carbon footprint.', N'Achievement', N'NABH source id: NABH6-ROM3-OE-F; PDF page: 146', 6),
  (N'NABH6-ROM3-OE-G', N'ROM.3', N'ROM.3.g', N'ROM.3 (g)', N'The organisation ensures financial sustainability of the hospital by balancing the financial aspects of healthcare delivery.', N'Achievement', N'NABH source id: NABH6-ROM3-OE-G; PDF page: 146', 7),
  (N'NABH6-ROM4-OE-A', N'ROM.4', N'ROM.4.a', N'ROM.4 (a)', N'The person heading the organisation has requisite and appropriate administrative qualifications and experience.', N'Commitment', N'NABH source id: NABH6-ROM4-OE-A; PDF page: 147', 1),
  (N'NABH6-ROM4-OE-B', N'ROM.4', N'ROM.4.b', N'ROM.4 (b)', N'The leader is responsible for and complies with the laid-down and applicable legislations, regulations and notifications.', N'Core', N'NABH source id: NABH6-ROM4-OE-B; PDF page: 147', 2),
  (N'NABH6-ROM4-OE-C', N'ROM.4', N'ROM.4.c', N'ROM.4 (c)', N'The leader appoints / participates in the recruitment of department leaders of the organisation who will assist in the day-to-day functioning of the organisation.', N'Commitment', N'NABH source id: NABH6-ROM4-OE-C; PDF page: 147', 3),
  (N'NABH6-ROM4-OE-D', N'ROM.4', N'ROM.4.d', N'ROM.4 (d)', N'The leader ensures that each organisational programme, service, site or department has effective leadership.', N'Achievement', N'NABH source id: NABH6-ROM4-OE-D; PDF page: 147', 4),
  (N'NABH6-ROM4-OE-E', N'ROM.4', N'ROM.4.e', N'ROM.4 (e)', N'The performance of the organisation’s leader is reviewed for effectiveness.', N'Achievement', N'NABH source id: NABH6-ROM4-OE-E; PDF page: 147', 5),
  (N'NABH6-ROM5-OE-A', N'ROM.5', N'ROM.5.a', N'ROM.5 (a)', N'The organisation has strategic and operational plans, including long-term and short-term goals commensurate to the organisation’s vision, mission and values in consultation with the various stakeholders.', N'Commitment', N'NABH source id: NABH6-ROM5-OE-A; PDF page: 147', 1),
  (N'NABH6-ROM5-OE-B', N'ROM.5', N'ROM.5.b', N'ROM.5 (b)', N'The organisation coordinates the functioning with departments and external agencies and monitors the progress in achieving the defined goals and objectives.*', N'Commitment', N'NABH source id: NABH6-ROM5-OE-B; PDF page: 147', 2),
  (N'NABH6-ROM5-OE-C', N'ROM.5', N'ROM.5.c', N'ROM.5 (c)', N'The organisation plans and budgets for its activities annually.', N'Commitment', N'NABH source id: NABH6-ROM5-OE-C; PDF page: 147', 3),
  (N'NABH6-ROM5-OE-D', N'ROM.5', N'ROM.5.d', N'ROM.5 (d)', N'The functioning of committees is reviewed for their effectiveness.', N'Achievement', N'NABH source id: NABH6-ROM5-OE-D; PDF page: 147', 4),
  (N'NABH6-ROM5-OE-E', N'ROM.5', N'ROM.5.e', N'ROM.5 (e)', N'The organisation documents the service standards that are measurable and monitors them.*', N'Commitment', N'NABH source id: NABH6-ROM5-OE-E; PDF page: 147', 5),
  (N'NABH6-ROM5-OE-F', N'ROM.5', N'ROM.5.f', N'ROM.5 (f)', N'Systems and processes are in place for change management.*', N'Excellence', N'NABH source id: NABH6-ROM5-OE-F; PDF page: 147', 6),
  (N'NABH6-ROM6-OE-A', N'ROM.6', N'ROM.6.a', N'ROM.6 (a)', N'Leadership ensures proactive risk management across the organisation.*', N'Core', N'NABH source id: NABH6-ROM6-OE-A; PDF page: 148', 1),
  (N'NABH6-ROM6-OE-B', N'ROM.6', N'ROM.6.b', N'ROM.6 (b)', N'Leadership provides resources for proactive risk-assessment and risk-reduction activities.', N'Commitment', N'NABH source id: NABH6-ROM6-OE-B; PDF page: 148', 2),
  (N'NABH6-ROM6-OE-C', N'ROM.6', N'ROM.6.c', N'ROM.6 (c)', N'Leadership ensures integration between quality improvement, risk-management and strategic planning within the organisation.', N'Commitment', N'NABH source id: NABH6-ROM6-OE-C; PDF page: 148', 3),
  (N'NABH6-ROM6-OE-D', N'ROM.6', N'ROM.6.d', N'ROM.6 (d)', N'Leadership ensures implementation of systems for internal and external reporting of system and process failures.*', N'Achievement', N'NABH source id: NABH6-ROM6-OE-D; PDF page: 148', 4),
  (N'NABH6-ROM6-OE-E', N'ROM.6', N'ROM.6.e', N'ROM.6 (e)', N'Leadership ensures that it has a documented agreement for all outsourced services that include service parameters.', N'Commitment', N'NABH source id: NABH6-ROM6-OE-E; PDF page: 148', 5),
  (N'NABH6-ROM6-OE-F', N'ROM.6', N'ROM.6.f', N'ROM.6 (f)', N'Leadership monitors the quality of the outsourced services and improvements are made as required.', N'Achievement', N'NABH source id: NABH6-ROM6-OE-F; PDF page: 148', 6),
  (N'NABH6-IMS1-OE-A', N'IMS.1', N'IMS.1.a', N'IMS.1 (a)', N'The organisation identifies the information needs of the patients, visitors, staff, management, external agencies and community. *', N'Core', N'NABH source id: NABH6-IMS1-OE-A; PDF page: 179', 1),
  (N'NABH6-IMS1-OE-B', N'IMS.1', N'IMS.1.b', N'IMS.1 (b)', N'Identified information needs are captured and/or disseminated.*', N'Commitment', N'NABH source id: NABH6-IMS1-OE-B; PDF page: 179', 2),
  (N'NABH6-IMS1-OE-C', N'IMS.1', N'IMS.1.c', N'IMS.1 (c)', N'Information management and technology acquisitions are commensurate with the identified information needs.', N'Commitment', N'NABH source id: NABH6-IMS1-OE-C; PDF page: 179', 3),
  (N'NABH6-IMS1-OE-D', N'IMS.1', N'IMS.1.d', N'IMS.1 (d)', N'A maintenance plan for information technology and communication network is implemented.', N'Commitment', N'NABH source id: NABH6-IMS1-OE-D; PDF page: 179', 4),
  (N'NABH6-IMS1-OE-E', N'IMS.1', N'IMS.1.e', N'IMS.1 (e)', N'Contingency plan ensures continuity of information capture, integration and dissemination.', N'Achievement', N'NABH source id: NABH6-IMS1-OE-E; PDF page: 179', 5),
  (N'NABH6-IMS1-OE-F', N'IMS.1', N'IMS.1.f', N'IMS.1 (f)', N'The organisation ensures that information resources are accurate and meet stakeholder requirements.', N'Commitment', N'NABH source id: NABH6-IMS1-OE-F; PDF page: 179', 6),
  (N'NABH6-IMS1-OE-G', N'IMS.1', N'IMS.1.g', N'IMS.1 (g)', N'The organisation contributes to external databases in accordance with the law and regulations.', N'Commitment', N'NABH source id: NABH6-IMS1-OE-G; PDF page: 179', 7),
  (N'NABH6-IMS1-OE-H', N'IMS.1', N'IMS.1.h', N'IMS.1 (h)', N'The organisation shall make efforts to use digital health technology to improve operational efficiency, patient safety and patient experience.', N'Excellence', N'NABH source id: NABH6-IMS1-OE-H; PDF page: 179', 8),
  (N'NABH6-IMS2-OE-A', N'IMS.2', N'IMS.2.a', N'IMS.2 (a)', N'Processes for data collection are standardised.', N'Commitment', N'NABH source id: NABH6-IMS2-OE-A; PDF page: 179', 1),
  (N'NABH6-IMS2-OE-B', N'IMS.2', N'IMS.2.b', N'IMS.2 (b)', N'Data is analysed to meet the information needs.', N'Commitment', N'NABH source id: NABH6-IMS2-OE-B; PDF page: 179', 2),
  (N'NABH6-IMS2-OE-C', N'IMS.2', N'IMS.2.c', N'IMS.2 (c)', N'The organisation disseminates the information in a timely and accurate manner.', N'Commitment', N'NABH source id: NABH6-IMS2-OE-C; PDF page: 179', 3),
  (N'NABH6-IMS2-OE-D', N'IMS.2', N'IMS.2.d', N'IMS.2 (d)', N'The organisation stores and retrieves data according to its information needs. *', N'Commitment', N'NABH source id: NABH6-IMS2-OE-D; PDF page: 179', 4),
  (N'NABH6-IMS2-OE-E', N'IMS.2', N'IMS.2.e', N'IMS.2 (e)', N'Clinical and managerial staff participate in selecting, integrating and using data for meeting the information needs.', N'Commitment', N'NABH source id: NABH6-IMS2-OE-E; PDF page: 179', 5),
  (N'NABH6-IMS3-OE-A', N'IMS.3', N'IMS.3.a', N'IMS.3 (a)', N'A unique identifier is assigned to the medical record.', N'Core', N'NABH source id: NABH6-IMS3-OE-A; PDF page: 180', 1),
  (N'NABH6-IMS3-OE-B', N'IMS.3', N'IMS.3.b', N'IMS.3 (b)', N'The contents of the medical record are identified and documented. *', N'Commitment', N'NABH source id: NABH6-IMS3-OE-B; PDF page: 180', 2),
  (N'NABH6-IMS3-OE-C', N'IMS.3', N'IMS.3.c', N'IMS.3 (c)', N'The medical record provides a complete, up-to-date and chronological account of patient care.', N'Core', N'NABH source id: NABH6-IMS3-OE-C; PDF page: 180', 3),
  (N'NABH6-IMS3-OE-D', N'IMS.3', N'IMS.3.d', N'IMS.3 (d)', N'Authorised staff make the entries in the medical record. *', N'Commitment', N'NABH source id: NABH6-IMS3-OE-D; PDF page: 180', 4),
  (N'NABH6-IMS3-OE-E', N'IMS.3', N'IMS.3.e', N'IMS.3 (e)', N'Entry in the medical record is signed, dated and timed.', N'Commitment', N'NABH source id: NABH6-IMS3-OE-E; PDF page: 180', 5),
  (N'NABH6-IMS3-OE-F', N'IMS.3', N'IMS.3.f', N'IMS.3 (f)', N'The author of the entry can be identified.', N'Commitment', N'NABH source id: NABH6-IMS3-OE-F; PDF page: 180', 6),
  (N'NABH6-IMS3-OE-G', N'IMS.3', N'IMS.3.g', N'IMS.3 (g)', N'The medical record has only authorised abbreviations.', N'Commitment', N'NABH source id: NABH6-IMS3-OE-G; PDF page: 180', 7),
  (N'NABH6-IMS4-OE-A', N'IMS.4', N'IMS.4.a', N'IMS.4 (a)', N'The medical record contains information regarding reasons for admission, diagnosis and care plan.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-A; PDF page: 181', 1),
  (N'NABH6-IMS4-OE-B', N'IMS.4', N'IMS.4.b', N'IMS.4 (b)', N'The medical record contains the details of assessments, re-assessments and consultations.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-B; PDF page: 181', 2),
  (N'NABH6-IMS4-OE-C', N'IMS.4', N'IMS.4.c', N'IMS.4 (c)', N'The medical record contains the results of investigations and the details of the care provided.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-C; PDF page: 181', 3),
  (N'NABH6-IMS4-OE-D', N'IMS.4', N'IMS.4.d', N'IMS.4 (d)', N'Operative and other procedures performed are incorporated in the medical record.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-D; PDF page: 181', 4),
  (N'NABH6-IMS4-OE-E', N'IMS.4', N'IMS.4.e', N'IMS.4 (e)', N'When a patient is transferred to another organisation, the medical record shall contain the details of the transfer.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-E; PDF page: 181', 5),
  (N'NABH6-IMS4-OE-F', N'IMS.4', N'IMS.4.f', N'IMS.4 (f)', N'The medical record contains a signed copy of the discharge summary.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-F; PDF page: 181', 6),
  (N'NABH6-IMS4-OE-G', N'IMS.4', N'IMS.4.g', N'IMS.4 (g)', N'In case of death, the medical record contains a copy of the medical certificate of the cause of death.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-G; PDF page: 181', 7),
  (N'NABH6-IMS4-OE-H', N'IMS.4', N'IMS.4.h', N'IMS.4 (h)', N'Care providers have access to current and past medical record.', N'Commitment', N'NABH source id: NABH6-IMS4-OE-H; PDF page: 181', 8),
  (N'NABH6-IMS5-OE-A', N'IMS.5', N'IMS.5.a', N'IMS.5 (a)', N'The organisation maintains the confidentiality of records, data and information.*', N'Core', N'NABH source id: NABH6-IMS5-OE-A; PDF page: 181', 1),
  (N'NABH6-IMS5-OE-B', N'IMS.5', N'IMS.5.b', N'IMS.5 (b)', N'The organisation maintains the integrity of records, data and information.', N'Core', N'NABH source id: NABH6-IMS5-OE-B; PDF page: 181', 2),
  (N'NABH6-IMS5-OE-C', N'IMS.5', N'IMS.5.c', N'IMS.5 (c)', N'The organisation maintains the security of records, data and information.*', N'Core', N'NABH source id: NABH6-IMS5-OE-C; PDF page: 181', 3),
  (N'NABH6-IMS5-OE-D', N'IMS.5', N'IMS.5.d', N'IMS.5 (d)', N'The organisation uses developments in appropriate technology for improving confidentiality, integrity and security.', N'Achievement', N'NABH source id: NABH6-IMS5-OE-D; PDF page: 181', 4),
  (N'NABH6-IMS5-OE-E', N'IMS.5', N'IMS.5.e', N'IMS.5 (e)', N'The organisation discloses privileged health information as authorised by the patient and / or as required by law.', N'Commitment', N'NABH source id: NABH6-IMS5-OE-E; PDF page: 181', 5),
  (N'NABH6-IMS5-OE-F', N'IMS.5', N'IMS.5.f', N'IMS.5 (f)', N'Request for access to information in the medical records by patients / physicians and other public agencies are addressed consistently.  *', N'Commitment', N'NABH source id: NABH6-IMS5-OE-F; PDF page: 181', 6),
  (N'NABH6-IMS6-OE-A', N'IMS.6', N'IMS.6.a', N'IMS.6 (a)', N'The organisation has an effective process for document control.*', N'Core', N'NABH source id: NABH6-IMS6-OE-A; PDF page: 182', 1),
  (N'NABH6-IMS6-OE-B', N'IMS.6', N'IMS.6.b', N'IMS.6 (b)', N'The organisation retains patient’s clinical records, data and information according to its requirements. *', N'Core', N'NABH source id: NABH6-IMS6-OE-B; PDF page: 182', 2),
  (N'NABH6-IMS6-OE-C', N'IMS.6', N'IMS.6.c', N'IMS.6 (c)', N'The retention process provides expected confidentiality and security.', N'Commitment', N'NABH source id: NABH6-IMS6-OE-C; PDF page: 182', 3),
  (N'NABH6-IMS6-OE-D', N'IMS.6', N'IMS.6.d', N'IMS.6 (d)', N'The destruction of medical records, data and information are in accordance with the written guidance. *', N'Commitment', N'NABH source id: NABH6-IMS6-OE-D; PDF page: 182', 4),
  (N'NABH6-IMS7-OE-A', N'IMS.7', N'IMS.7.a', N'IMS.7 (a)', N'The medical records are reviewed periodically.', N'Core', N'NABH source id: NABH6-IMS7-OE-A; PDF page: 182', 1),
  (N'NABH6-IMS7-OE-B', N'IMS.7', N'IMS.7.b', N'IMS.7 (b)', N'The review uses a representative sample based on statistical principles.', N'Commitment', N'NABH source id: NABH6-IMS7-OE-B; PDF page: 182', 2),
  (N'NABH6-IMS7-OE-C', N'IMS.7', N'IMS.7.c', N'IMS.7 (c)', N'The review is conducted by identified individuals.', N'Commitment', N'NABH source id: NABH6-IMS7-OE-C; PDF page: 182', 3),
  (N'NABH6-IMS7-OE-D', N'IMS.7', N'IMS.7.d', N'IMS.7 (d)', N'The review of records is based on identified parameters.', N'Commitment', N'NABH source id: NABH6-IMS7-OE-D; PDF page: 182', 4),
  (N'NABH6-IMS7-OE-E', N'IMS.7', N'IMS.7.e', N'IMS.7 (e)', N'The review process includes records of both active and discharged patients.', N'Commitment', N'NABH source id: NABH6-IMS7-OE-E; PDF page: 182', 5),
  (N'NABH6-IMS7-OE-F', N'IMS.7', N'IMS.7.f', N'IMS.7 (f)', N'The review points out and documents any deficiencies in records.', N'Commitment', N'NABH source id: NABH6-IMS7-OE-F; PDF page: 182', 6),
  (N'NABH6-IMS7-OE-G', N'IMS.7', N'IMS.7.g', N'IMS.7 (g)', N'Appropriate corrective and preventive measures are undertaken.', N'Commitment', N'NABH source id: NABH6-IMS7-OE-G; PDF page: 182', 7),
  (N'NABH6-IPC1-OE-A', N'IPC.1', N'IPC.1.a', N'IPC.1 (a)', N'The infection prevention and control programme is documented, which aims at preventing and reducing the risk of healthcare associated infections in the hospital.*', N'Core', N'NABH source id: NABH6-IPC1-OE-A; PDF page: 124', 1),
  (N'NABH6-IPC1-OE-B', N'IPC.1', N'IPC.1.b', N'IPC.1 (b)', N'The infection prevention and control programme identifies high-risk activities and has written guidance to prevent and manage infections for these activities.*', N'Commitment', N'NABH source id: NABH6-IPC1-OE-B; PDF page: 124', 2),
  (N'NABH6-IPC1-OE-C', N'IPC.1', N'IPC.1.c', N'IPC.1 (c)', N'The infection prevention and control programme is reviewed and updated at least once a year.', N'Commitment', N'NABH source id: NABH6-IPC1-OE-C; PDF page: 124', 3),
  (N'NABH6-IPC1-OE-D', N'IPC.1', N'IPC.1.d', N'IPC.1 (d)', N'The infection prevention and control programme is reviewed based on infection prevention and control assessment tool.', N'Achievement', N'NABH source id: NABH6-IPC1-OE-D; PDF page: 124', 4),
  (N'NABH6-IPC1-OE-E', N'IPC.1', N'IPC.1.e', N'IPC.1 (e)', N'The organisation has a multi-disciplinary infection prevention and control committee, which co-ordinates all infection prevention and control activities.*', N'Commitment', N'NABH source id: NABH6-IPC1-OE-E; PDF page: 124', 5),
  (N'NABH6-IPC1-OE-F', N'IPC.1', N'IPC.1.f', N'IPC.1 (f)', N'The organisation has an infection Prevention and control team, which coordinates the implementation of all infection prevention and control activities.*', N'Commitment', N'NABH source id: NABH6-IPC1-OE-F; PDF page: 124', 6),
  (N'NABH6-IPC1-OE-G', N'IPC.1', N'IPC.1.g', N'IPC.1 (g)', N'The organisation has designated infection prevention and control officer as part of the infection prevention and control team.*', N'Commitment', N'NABH source id: NABH6-IPC1-OE-G; PDF page: 124', 7),
  (N'NABH6-IPC1-OE-H', N'IPC.1', N'IPC.1.h', N'IPC.1 (h)', N'The organisation has designated infection prevention and control nurse(s) as part of the infection prevention and control team.*', N'Commitment', N'NABH source id: NABH6-IPC1-OE-H; PDF page: 124', 8),
  (N'NABH6-IPC1-OE-I', N'IPC.1', N'IPC.1.i', N'IPC.1 (i)', N'The organisation implements information, education and communication programme for infection prevention and control activities for the community.', N'Commitment', N'NABH source id: NABH6-IPC1-OE-I; PDF page: 124', 9),
  (N'NABH6-IPC1-OE-J', N'IPC.1', N'IPC.1.j', N'IPC.1 (j)', N'The organisation participates in managing community outbreaks.', N'Commitment', N'NABH source id: NABH6-IPC1-OE-J; PDF page: 124', 10),
  (N'NABH6-IPC2-OE-A', N'IPC.2', N'IPC.2.a', N'IPC.2 (a)', N'The management makes available resources required for the infection prevention and control programme including allocation of adequate funds from its annual budget.', N'Core', N'NABH source id: NABH6-IPC2-OE-A; PDF page: 125', 1),
  (N'NABH6-IPC2-OE-B', N'IPC.2', N'IPC.2.b', N'IPC.2 (b)', N'Adequate and appropriate personal protective equipment, soaps, and disinfectants are available and used correctly.', N'Commitment', N'NABH source id: NABH6-IPC2-OE-B; PDF page: 125', 2),
  (N'NABH6-IPC2-OE-C', N'IPC.2', N'IPC.2.c', N'IPC.2 (c)', N'Adequate and appropriate facilities for hand hygiene in all patient-care areas are accessible to healthcare providers.', N'Core', N'NABH source id: NABH6-IPC2-OE-C; PDF page: 125', 3),
  (N'NABH6-IPC2-OE-D', N'IPC.2', N'IPC.2.d', N'IPC.2 (d)', N'Isolation / barrier nursing facilities are available.', N'Commitment', N'NABH source id: NABH6-IPC2-OE-D; PDF page: 125', 4),
  (N'NABH6-IPC3-OE-A', N'IPC.3', N'IPC.3.a', N'IPC.3 (a)', N'The organisation adheres to standard precautions at all times.*', N'Core', N'NABH source id: NABH6-IPC3-OE-A; PDF page: 125', 1),
  (N'NABH6-IPC3-OE-B', N'IPC.3', N'IPC.3.b', N'IPC.3 (b)', N'The organisation adheres to hand-hygiene guidelines.*', N'Core', N'NABH source id: NABH6-IPC3-OE-B; PDF page: 125', 2),
  (N'NABH6-IPC3-OE-C', N'IPC.3', N'IPC.3.c', N'IPC.3 (c)', N'The organisation adheres to transmission-based precautions.*', N'Commitment', N'NABH source id: NABH6-IPC3-OE-C; PDF page: 125', 3),
  (N'NABH6-IPC3-OE-D', N'IPC.3', N'IPC.3.d', N'IPC.3 (d)', N'The organisation adheres to safe injection and infusion practices.*', N'Core', N'NABH source id: NABH6-IPC3-OE-D; PDF page: 125', 4),
  (N'NABH6-IPC3-OE-E', N'IPC.3', N'IPC.3.e', N'IPC.3 (e)', N'Appropriate antimicrobial usage policy is established and documented*', N'Commitment', N'NABH source id: NABH6-IPC3-OE-E; PDF page: 125', 5),
  (N'NABH6-IPC3-OE-F', N'IPC.3', N'IPC.3.f', N'IPC.3 (f)', N'The organisation implements the antimicrobial stewardship programme and monitors the use of antimicrobial agents.', N'Core', N'NABH source id: NABH6-IPC3-OE-F; PDF page: 125', 6),
  (N'NABH6-IPC4-OE-A', N'IPC.4', N'IPC.4.a', N'IPC.4 (a)', N'The organisation has appropriate engineering controls to prevent infections.*', N'Commitment', N'NABH source id: NABH6-IPC4-OE-A; PDF page: 126', 1),
  (N'NABH6-IPC4-OE-B', N'IPC.4', N'IPC.4.b', N'IPC.4 (b)', N'The organisation designs and implements a plan to reduce the risk of infection during construction and renovation.*', N'Commitment', N'NABH source id: NABH6-IPC4-OE-B; PDF page: 126', 2),
  (N'NABH6-IPC4-OE-C', N'IPC.4', N'IPC.4.c', N'IPC.4 (c)', N'The organisation adheres to housekeeping procedures.*', N'Core', N'NABH source id: NABH6-IPC4-OE-C; PDF page: 126', 3),
  (N'NABH6-IPC4-OE-D', N'IPC.4', N'IPC.4.d', N'IPC.4 (d)', N'Biomedical waste (BMW) is handled appropriately and safely.', N'Core', N'NABH source id: NABH6-IPC4-OE-D; PDF page: 126', 4),
  (N'NABH6-IPC4-OE-E', N'IPC.4', N'IPC.4.e', N'IPC.4 (e)', N'The organisation adheres to laundry and linen management processes.*', N'Commitment', N'NABH source id: NABH6-IPC4-OE-E; PDF page: 126', 5),
  (N'NABH6-IPC4-OE-F', N'IPC.4', N'IPC.4.f', N'IPC.4 (f)', N'The organisation adheres to kitchen sanitation and food-handling issues.*', N'Commitment', N'NABH source id: NABH6-IPC4-OE-F; PDF page: 126', 6),
  (N'NABH6-IPC5-OE-A', N'IPC.5', N'IPC.5.a', N'IPC.5 (a)', N'The organisation takes action to prevent catheter-associated urinary tract Infections.', N'Commitment', N'NABH source id: NABH6-IPC5-OE-A; PDF page: 126', 1),
  (N'NABH6-IPC5-OE-B', N'IPC.5', N'IPC.5.b', N'IPC.5 (b)', N'The organisation takes action to prevent ventilator- associated pneumonia.', N'Commitment', N'NABH source id: NABH6-IPC5-OE-B; PDF page: 126', 2),
  (N'NABH6-IPC5-OE-C', N'IPC.5', N'IPC.5.c', N'IPC.5 (c)', N'The organisation takes action to prevent central line associated blood stream infections.', N'Commitment', N'NABH source id: NABH6-IPC5-OE-C; PDF page: 126', 3),
  (N'NABH6-IPC5-OE-D', N'IPC.5', N'IPC.5.d', N'IPC.5 (d)', N'The organisation takes action to prevent surgical site infections.', N'Commitment', N'NABH source id: NABH6-IPC5-OE-D; PDF page: 126', 4),
  (N'NABH6-IPC6-OE-A', N'IPC.6', N'IPC.6.a', N'IPC.6 (a)', N'The scope of surveillance incorporates tracking and analysing of infection risks, rates and trends.', N'Core', N'NABH source id: NABH6-IPC6-OE-A; PDF page: 127', 1),
  (N'NABH6-IPC6-OE-B', N'IPC.6', N'IPC.6.b', N'IPC.6 (b)', N'Verification of data is done regularly by the infection prevention and control team.', N'Commitment', N'NABH source id: NABH6-IPC6-OE-B; PDF page: 127', 2);
INSERT #prac(code, name, statement, objective, keywords) VALUES
  (N'AAC-PT-001', N'Clinical Service Portfolio Governance', N'Maintain a controlled service portfolio that records community/service-need rationale, defined clinical and departmental scope, diagnostic and treatment capability, qualified staffing, care-setting coverage and prominent public display.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Governance; Medical Administration; Operations
Suggested owner: Medical Superintendent / Clinical Services Head
Trigger / frequency: At service establishment or change; periodic management review

Procedure / key activities:
1) Document community/service needs considered. 2) Define each clinical service and departmental scope. 3) Record diagnostic and treatment support. 4) map qualified personnel and outpatient, inpatient, daycare and emergency coverage as applicable. 5) Approve and publish the service directory. 6) Review changes and withdraw obsolete displays.

Evidence expectations:
Approved service portfolio; departmental scope documents; staffing/qualification matrix; diagnostic and treatment capability records; displayed service directory; review/approval records.', N'Services offered are defined, aligned to community needs, supported by appropriate capability and personnel, and clearly communicated.', N'NABH 6th Edition, AAC, AAC-PT-001'),
  (N'AAC-PT-002', N'Patient Registration, Identification and Admission Control', N'Operate a standardised registration and admission process with unique patient identification, capability-based acceptance, documented bed-unavailability arrangements and clinically prioritised access.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Patient Access; Front Office; Admission; Emergency; Medical Administration
Suggested owner: Patient Services / Admission Manager
Trigger / frequency: Every registration/admission; review after process or capacity changes

Procedure / key activities:
1) Maintain approved written registration/admission guidance. 2) Generate and validate a unique patient identifier at registration completion. 3) Check service capability before acceptance. 4) Apply clinical-needs-based prioritisation. 5) Follow and document escalation/placement arrangements when beds are unavailable. 6) Monitor exceptions and duplicate identity risks.

Evidence expectations:
Approved SOP; registration logs; unique-ID audit reports; admission decision records; triage/priority records; bed-unavailability/overflow register; exception reports and corrective actions.', N'Patients are registered and admitted consistently, uniquely identified, accepted within organisational capability and prioritised by clinical need.', N'NABH 6th Edition, AAC, AAC-PT-002'),
  (N'AAC-PT-003', N'Patient Transfer and Referral Coordination', N'Ensure safe and appropriate transfer-in, transfer-out and referral through clinical suitability review, matched escort capability and a structured clinical/treatment handoff summary.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Emergency; Inpatient Services; Patient Transfer; Clinical Departments
Suggested owner: Transfer Coordinator / Treating Clinician
Trigger / frequency: Every transfer-in, transfer-out or referral

Procedure / key activities:
1) Verify clinical indication and receiving/ sending facility arrangements. 2) Assess patient condition and transfer risks. 3) Determine escort personnel and required support based on clinical condition. 4) Prepare and hand over patient-condition and treatment summary. 5) Record acceptance, departure, handoff and exceptions. 6) Review adverse events and transfer delays.

Evidence expectations:
Transfer/referral SOP; transfer checklist; clinical stability/transfer assessment; escort allocation; transfer summary; receiving-facility communication; transfer register; incident and review records.', N'Transfer and referral decisions are appropriate, accompanied by personnel suited to clinical need and supported by adequate clinical information.', N'NABH 6th Edition, AAC, AAC-PT-003'),
  (N'AAC-PT-004', N'Initial Assessment and Care Planning', N'Provide standardised, timely initial assessments by qualified personnel across all patient-care settings, with required nursing assessment, documented inpatient care plan, clinician countersignature within 24 hours and identification of post-discharge needs.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Services; Nursing; Emergency; Daycare; Inpatient Services
Suggested owner: Clinical Department Heads / Nursing Head
Trigger / frequency: At each patient episode/admission; countersignature SLA monitored continuously

Procedure / key activities:
1) Define standard assessment formats by patient setting. 2) Maintain qualification/privilege criteria for assessors. 3) Set acuity-based assessment timeframes. 4) Complete nursing assessment for daycare and inpatient admissions at admission and document it. 5) Generate inpatient care plan from assessment. 6) Obtain clinician-in-charge countersignature within 24 hours. 7) Record special post-discharge care needs.

Evidence expectations:
Approved assessment protocols/forms; staff credential and privilege records; timestamped assessment records; nursing assessment records; care plans; countersignature timestamps/SLA report; discharge-needs fields and audit samples.', N'Initial assessments are consistent, performed by qualified staff within patient-need-based timeframes and translated into documented, authorised care plans.', N'NABH 6th Edition, AAC, AAC-PT-004'),
  (N'AAC-PT-005', N'Patient Reassessment and Clinical Deterioration Response', N'Maintain a documented reassessment process that evaluates treatment response, guides further treatment/discharge, updates inpatient care plans, communicates outpatient follow-up and triggers prompt intervention when deterioration warning signs are identified.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Services; Nursing; Patient Safety; Emergency; Quality
Suggested owner: Clinical Department Heads / Nursing Head
Trigger / frequency: At clinically appropriate intervals; on condition change; before treatment/discharge decisions

Procedure / key activities:
1) Define reassessment intervals and escalation criteria by clinical context. 2) Record response to treatment and next clinical decisions. 3) Monitor and modify inpatient care plans where indicated. 4) Document reassessments by direct-care staff. 5) Communicate outpatient follow-up instructions. 6) Implement early-warning recognition and escalation workflow. 7) Record intervention, response and closure for deterioration events.

Evidence expectations:
Reassessment policy; timestamped clinical/nursing notes; updated care plans; outpatient follow-up instructions; early warning score/trigger records where used; escalation alerts; intervention and outcome records; audit and trend reports.', N'Changes in patient condition are recognised and acted upon promptly; reassessment informs ongoing care and discharge decisions.', N'NABH 6th Edition, AAC, AAC-PT-005'),
  (N'AAC-PT-006', N'Laboratory Service and Specimen Management', N'Govern laboratory scope, capacity, competent personnel, specimen lifecycle, turnaround times, critical-result communication, standard reporting, report amendment and quality-assured referral testing.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Laboratory; Clinical Services; Procurement / Outsourcing
Suggested owner: Laboratory Head
Trigger / frequency: Per specimen/test; periodic capacity review

Procedure / key activities:
Define service menu; maintain equipment and staffing; credential personnel; control requisition, collection, identification, handling, transport, processing and disposal; monitor TAT; communicate critical results; standardise reports; control amendments; qualify outsourced laboratories.

Evidence expectations:
Scope/capacity records; equipment maintenance; credentials; SOPs; specimen logs; TAT reports; critical-result logs; amendment trail; outsourced lab quality assessment.', N'Laboratory services are aligned to scope, controlled end-to-end and supported by reliable reporting.', N'NABH 6th Edition, AAC, AAC-PT-006'),
  (N'AAC-PT-007', N'Laboratory Quality Assurance and Safety', N'Operate a laboratory quality and safety programme incorporating internal QC, external proficiency assurance, clinico-pathological review, personnel training and protective measures.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Laboratory; Quality; Occupational Health & Safety
Suggested owner: Laboratory Head / Quality Manager
Trigger / frequency: Continuous programme; scheduled QC/EQA and safety review

Procedure / key activities:
Approve programme; perform/review internal QC; participate in proficiency testing/EQA; conduct clinico-pathological meetings; implement safety controls; train personnel; provide safety measures; record deviations and actions.

Evidence expectations:
QA programme; IQC records; EQA/PT reports; meeting minutes; safety inspections; training and PPE records; incident/action logs.', N'Laboratory result quality and personnel safety are systematically assured.', N'NABH 6th Edition, AAC, AAC-PT-007'),
  (N'AAC-PT-008', N'Imaging Service Governance and Reporting', N'Control imaging scope, regulatory compliance, infrastructure, workforce competence, turnaround times, critical-result communication, standard reporting, report amendments and quality-assured outsourced imaging.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Radiology / Imaging; Clinical Services; Compliance; Outsourcing
Suggested owner: Radiology Head
Trigger / frequency: Per imaging episode; periodic capacity/compliance review

Procedure / key activities:
Define imaging scope; maintain legal compliance evidence; maintain infrastructure/equipment and staffing; verify competence; monitor TAT; communicate critical results immediately; standardise reports; manage amendments; assess outsourced providers.

Evidence expectations:
Scope; licences/compliance records; equipment maintenance; credentials; TAT dashboard; critical-result logs; report templates; amendment trail; outsourced provider assessment.', N'Imaging services are compliant, appropriately resourced and provide timely, reliable results.', N'NABH 6th Edition, AAC, AAC-PT-008'),
  (N'AAC-PT-009', N'Imaging Quality, Peer Review and Radiation Safety', N'Implement imaging QA and radiation-safety controls, including clinical appropriateness, peer review, clinico-radiological meetings, CAPA, patient screening, device testing, training and signage.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Radiology / Imaging; Radiation Safety; Quality; Facilities
Suggested owner: Radiology Head / Radiation Safety Officer
Trigger / frequency: Before each imaging procedure; periodic peer review/device testing

Procedure / key activities:
Operate imaging QA; verify indication appropriateness; conduct sampled peer review; hold clinico-radiological meetings; document CAPA; implement radiation-safety programme; screen patients; provide/use safety devices; test devices periodically; train staff; display signage.

Evidence expectations:
QA plan; appropriateness checks; peer-review reports; meeting minutes; CAPA; radiation programme; screening forms; device records/test reports; training records; signage inspections.', N'Imaging quality and radiation risks are controlled, reviewed and evidenced.', N'NABH 6th Edition, AAC, AAC-PT-009'),
  (N'AAC-PT-010', N'Multidisciplinary Care Coordination and Handover', N'Establish accountable care ownership, coordinated multidisciplinary care, shared clinical information, standardised handovers, safe internal transfers, controlled referrals, predictable timelines and closed-loop critical-alert response.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Medical; Nursing; Operations; Patient Safety
Suggested owner: Medical Superintendent / Nursing Head
Trigger / frequency: Throughout care; every handover, transfer, referral and critical alert

Procedure / key activities:
Assign qualified care owner; coordinate across settings; share care and response information; use standard handover at shifts and unit transfers; perform safe transfers; follow written referral guidance; monitor timelines and communicate schedule changes; track critical alerts to intervention confirmation.

Evidence expectations:
Care assignment; multidisciplinary notes; handover records; transfer checklists; referral SOP/records; service timeline reports; schedule notifications; critical alert closure records.', N'Care remains coordinated across providers and settings, with reliable transitions and timely response.', N'NABH 6th Edition, AAC, AAC-PT-010'),
  (N'AAC-PT-011', N'Preventive and Promotive Care Programme', N'Govern preventive and promotive services through documented guidance, context- and age-appropriate NCD screening, applicable mental health screening/intervention advice, immunisation advice and multidisciplinary lifestyle education.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Preventive Health; Clinical Services; Nursing; Health Education
Suggested owner: Preventive Health Lead / Clinical Head
Trigger / frequency: Programme design; applicable encounters; periodic review

Procedure / key activities:
Define scope and guidance; develop evidence-based contextual age-specific NCD screening; define applicable mental health screening and intervention advice; define paediatric/adult immunisation advice; organise multidisciplinary lifestyle education; monitor delivery.

Evidence expectations:
Guidance; screening protocols; screening/advice records; referrals/interventions; immunisation counselling; education materials; session records; programme monitoring.', N'Preventive and promotive services are delivered consistently and collaboratively within scope.', N'NABH 6th Edition, AAC, AAC-PT-011'),
  (N'AAC-PT-012', N'Discharge Planning and Coordination', N'Plan discharge with patients/families, coordinate involved departments/agencies, manage special pathways, provide required summaries, execute planned discharge, arrange applicable domiciliary care and improve discharge timeliness.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Discharge Desk; Nursing; Medical; Social Work; Medical Records
Suggested owner: Discharge Coordinator / Nursing Head
Trigger / frequency: Every discharge; special pathway as applicable; periodic performance review

Procedure / key activities:
Plan with patient/family; coordinate stakeholders; apply medico-legal, absconded and DAMA processes; provide summary to all discharged patients including DAMA; track planned versus actual discharge; arrange domiciliary visits where applicable; monitor discharge time and improve against benchmarks.

Evidence expectations:
Discharge plan; consultation record; coordination checklist; special-case records; summary issue log; timestamps; domiciliary visit records; TAT dashboard and improvement actions.', N'Discharge is coordinated, documented, patient-centred and progressively improved.', N'NABH 6th Edition, AAC, AAC-PT-012'),
  (N'AAC-PT-013', N'Discharge Summary Content and Communication', N'Maintain a standardised discharge-summary structure and ensure timely communication of follow-up, medication, care and urgent-care instructions, including cause of death in case summaries where applicable.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Medical Records; Clinical Services; Pharmacy; Nursing
Suggested owner: Medical Records Head / Clinical Head
Trigger / frequency: Every discharge; template review after process change

Procedure / key activities:
Approve standard template; provide summary at discharge; capture follow-up advice, medication and other instructions in understandable language; include when/how to seek urgent care; include cause of death in case summary where applicable; audit completeness.

Evidence expectations:
Approved template; completed summaries; issue timestamps; medication instructions; follow-up and urgent-care advice; death case summaries; completeness audits and corrective actions.', N'Patients/families receive consistent, understandable information supporting continuity and safe care after discharge.', N'NABH 6th Edition, AAC, AAC-PT-013'),
  (N'COP-PT-001', N'Uniform Care, Patient Identification and Clinical Pathway Governance', N'Govern uniform patient care across settings through written guidance, two-identifier patient identification, evidence-based guidelines/protocols, clinical pathways, appropriate multidisciplinary care and safe telemedicine.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Governance; Medical Services; Nursing; Health Information / IT
Suggested owner: Medical Superintendent / Clinical Governance Committee
Trigger / frequency: At care delivery; pathway review periodically; telemedicine service review

Procedure / key activities:
Approve service-specific clinical guidance; standardise patient identification with at least two identifiers; adopt evidence-based guidelines/protocols; develop pathways for relevant conditions; monitor adherence across care settings; periodically review pathways; plan multidisciplinary/multispeciality care where appropriate; govern telemedicine privacy, security, clinical suitability and documentation.

Evidence expectations:
Approved policies/guidelines; patient ID audit; pathway documents and adherence audits; multidisciplinary care plans; pathway review minutes; telemedicine SOP, access/security controls and encounter records.', N'Care is consistent across settings, correctly identifies patients and follows approved evidence-based pathways.', N'NABH 6th Edition, COP, COP-PT-001'),
  (N'COP-PT-002', N'Emergency Department Readiness, Triage and Patient Flow', N'Maintain an accessible, resourced emergency service with statutory/medico-legal compliance, crowd management, triage, reassessment, documented disposition, patient-facing notes, quality assurance and pathways for deaths on arrival/soon after arrival.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Emergency Medicine; Nursing; Patient Access; Medical Records; Quality
Suggested owner: Emergency Department Head
Trigger / frequency: Continuous readiness; each emergency attendance; QA review periodically

Procedure / key activities:
Maintain identified emergency area and readiness; monitor crowding and implement controls; follow statutory and medico-legal procedures; triage every arrival; reassess waiting patients when status changes; document admission/discharge/transfer; issue discharge/transfer notes; operate QA programme; maintain defined pathways for dead-on-arrival and early-death cases.

Evidence expectations:
ED layout/resource checklist; statutory and medico-legal records; triage timestamps; reassessment records; disposition register; discharge/transfer notes; crowding dashboard; QA reports; DOA/early-death records.', N'Emergency patients receive timely, prioritised care and safe, traceable disposition.', N'NABH 6th Edition, COP, COP-PT-002'),
  (N'COP-PT-003', N'Ambulance Service Readiness and Pre-arrival Care', N'Ensure ambulance access and capacity aligned to service scope, suitable infrastructure and vehicles, trained crews, daily readiness checks, reliable communications and early treatment opportunities during transit.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Emergency Medicine; Ambulance Operations; Facilities; Biomedical Engineering
Suggested owner: Ambulance Services Lead / Emergency Head
Trigger / frequency: Daily vehicle checks; each dispatch; periodic capability review

Procedure / key activities:
Assess ambulance capacity against service scope; provide access/parking; maintain vehicle fitness and equipment; credential and train crew; complete daily checks of vehicle, equipment, emergency medicines and consumables; test communication system; establish pre-arrival clinical coordination to identify feasible early treatment.

Evidence expectations:
Ambulance service agreement/fleet register; access/parking inspection; fitness/maintenance records; crew credentials; daily checklists; medication/consumable logs; communication test logs; dispatch and pre-arrival coordination records.', N'Ambulance transport is safe, appropriately staffed/equipped and clinically coordinated.', N'NABH 6th Edition, COP, COP-PT-003'),
  (N'COP-PT-004', N'Community Emergency and Disaster Clinical Preparedness', N'Identify community emergency, epidemic and disaster scenarios; maintain and resource a documented response plan; and test the plan at least twice annually.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Disaster Management; Emergency; Supply Chain; Facilities; Clinical Services
Suggested owner: Disaster Management Committee / Hospital Administrator
Trigger / frequency: Plan review periodically; test at least twice a year; activate on event

Procedure / key activities:
Identify potential scenarios; assess clinical and operational impact; maintain documented response plan; define command, communication and patient-care arrangements; ensure medical supplies, equipment and materials; conduct at least two tests per year; document outcomes and corrective actions.

Evidence expectations:
Hazard/risk assessment; approved disaster plan; resource inventory; stock readiness reports; drill schedules and reports; attendance; corrective action tracker; activation logs.', N'The organisation can mobilise clinical resources and manage community emergencies and disasters through tested arrangements.', N'NABH 6th Edition, COP, COP-PT-004'),
  (N'COP-PT-005', N'Cardio-Pulmonary Resuscitation Readiness and Event Review', N'Maintain organisation-wide CPR availability, role clarity, distributed equipment/medication readiness, event documentation, multidisciplinary post-event analysis and evidence-based corrective/preventive action.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Emergency; Nursing; Critical Care; Biomedical Engineering; Pharmacy; Quality
Suggested owner: Resuscitation Committee / Emergency Head
Trigger / frequency: Continuous readiness; every CPR event; post-event review

Procedure / key activities:
Define CPR response model and team roles; ensure service availability at all times; position and check equipment/medications across relevant areas; document each event; convene multidisciplinary review; identify lessons and implement corrective/preventive measures; track closure.

Evidence expectations:
CPR policy; team roster/role matrix; crash-cart checks; equipment/medication expiry logs; CPR records; committee minutes; event analysis; CAPA tracker and effectiveness review.', N'CPR response is available, coordinated, documented and continuously improved.', N'NABH 6th Edition, COP, COP-PT-005'),
  (N'COP-PT-006', N'Nursing Care Planning, Assignment and Acuity-Based Staffing', N'Govern nursing care through written guidance and clinical protocols, appropriate care assignment, acuity-based staffing, documented integration with overall care, adequate equipment and decisions within nursing scope.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Nursing; Human Resources; Clinical Services; Biomedical Engineering
Suggested owner: Nursing Superintendent
Trigger / frequency: Each shift/assignment; staffing review based on patient acuity; periodic governance review

Procedure / key activities:
Maintain nursing care guidance; assign patients based on clinical/nursing needs and competence; assess patient acuity and deploy staffing accordingly; integrate nursing plans with overall care plan and document; provide and maintain adequate equipment; define decision rights and escalation boundaries within nursing scope.

Evidence expectations:
Nursing SOPs/protocols; patient assignment sheets; acuity records; staffing rosters; nursing care plans; equipment inventory/maintenance; delegation and scope-of-practice records; audit results.', N'Nursing resources and decisions are aligned to patient needs and integrated into coordinated care.', N'NABH 6th Edition, COP, COP-PT-006'),
  (N'COP-PT-007', N'Clinical Procedure Safety and Documentation', N'Control clinical procedures through clinical-need justification, written guidance, qualified personnel, wrong-patient/procedure/site safeguards, applicable informed consent, monitoring and accurate patient-record documentation.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Departments; Nursing; Patient Safety; Medical Records
Suggested owner: Clinical Governance Committee / Department Heads
Trigger / frequency: Before, during and after each procedure

Procedure / key activities:
Confirm clinical indication; use approved procedure guidance; verify qualifications and assigned roles; perform patient/procedure/site verification; obtain applicable informed consent from performing personnel; monitor during and after procedure; document accurately; review adverse events and near misses.

Evidence expectations:
Procedure SOPs; clinical indication; staff credentials/privileges; verification checklist; consent records; monitoring charts; procedure notes; adverse-event/near-miss reports.', N'Clinical procedures are justified, performed by competent personnel, monitored and documented safely.', N'NABH 6th Edition, COP, COP-PT-007'),
  (N'COP-PT-008', N'Blood and Blood Component Transfusion Governance', N'Govern transfusion scope and the blood/component lifecycle through written processes, safe storage, rational use, defined availability timeframes, post-transfusion reaction capture/analysis and quality assurance.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Blood Bank / Transfusion Medicine; Clinical Services; Nursing; Quality
Suggested owner: Transfusion Medicine Head / Blood Bank In-charge
Trigger / frequency: Each blood/component transaction and transfusion; ongoing QA

Procedure / key activities:
Define transfusion scope; establish and implement written processes for collection, testing, storage and distribution; maintain safe storage through transfusion; apply safe/rational use controls; define and monitor emergency/routine availability timeframes; collect post-transfusion forms; identify and analyse reactions; implement preventive/corrective action; run QA programme.

Evidence expectations:
Approved scope and SOPs; collection/testing/storage/distribution logs; temperature records; issue/compatibility records; transfusion orders; turnaround reports; post-transfusion forms; reaction register; analysis/CAPA; QA reports.', N'Blood and components are available, handled and used safely, with reactions analysed for improvement.', N'NABH 6th Edition, COP, COP-PT-008'),
  (N'COP-PT-009', N'ICU/HDU Clinical Governance and Capacity Management', N'Provide systematic ICU/HDU care under written guidance and defined admission/discharge criteria, with adequate staff/equipment, bed-shortage procedures, infection control, quality assurance and periodic patient/family counselling.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Critical Care; Nursing; Infection Prevention; Biomedical Engineering; Quality
Suggested owner: Critical Care Head / ICU In-charge
Trigger / frequency: Continuous readiness; each admission/discharge; periodic counselling and QA

Procedure / key activities:
Maintain ICU/HDU clinical guidance; define and apply admission/discharge criteria; roster adequate competent staff; maintain equipment readiness; activate bed-shortage procedures; follow infection prevention and control practices; implement QA programme; counsel patient/family periodically and document.

Evidence expectations:
ICU/HDU SOPs; admission/discharge criteria and records; staffing roster/competency; equipment checks; bed-shortage escalation records; IPC audits; QA reports; counselling records.', N'ICU/HDU care is systematic, adequately resourced, infection-controlled and responsive to patient/family needs.', N'NABH 6th Edition, COP, COP-PT-009'),
  (N'COP-PT-010', N'Obstetric Services Governance and Care', N'Organise and deliver safe obstetric services, including high-risk case identification and referral, competent care providers, antenatal and perinatal care, respectful maternity care, birth-companion support, maternal nutrition and neonatal support capability.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Obstetrics & Gynaecology; Nursing; Neonatology; Quality
Suggested owner: Head of Obstetrics / Medical Superintendent
Trigger / frequency: Every obstetric episode; review at defined clinical governance intervals

Procedure / key activities:
1) Approve obstetric service scope and protocols. 2) Identify high-risk pregnancies and document referral/escalation decisions. 3) Verify competency of personnel caring for high-risk cases. 4) Provide and document antenatal, peri-natal and post-natal care. 5) Protect privacy, dignity and confidentiality; educate pregnant woman and companion. 6) Support birth companionship and maternal nutrition assessment. 7) Ensure neonatal support capability for high-risk deliveries. 8) Verify compliance with applicable ART requirements where services are provided.

Evidence expectations:
Obstetric service protocols; high-risk registers; referral records; staff competency files; antenatal/perinatal/postnatal records; consent and education records; privacy audits; maternal nutrition assessments; neonatal capability records; ART compliance records where applicable.', N'Obstetric care is safe, coordinated, respectful and supported by competent personnel and appropriate referral/neonatal capability.', N'NABH 6th Edition, COP, COP-PT-010'),
  (N'COP-PT-011', N'Paediatric and Neonatal Care Governance', N'Provide safe paediatric and neonatal services through age-appropriate competency, guideline-based neonatal care, special-care arrangements, comprehensive paediatric assessment, child safeguarding and family education.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Paediatrics; Neonatology; Nursing; Child Protection; Quality
Suggested owner: Head of Paediatrics / Neonatology
Trigger / frequency: Every paediatric/neonatal episode; periodic safeguarding and competency review

Procedure / key activities:
1) Approve paediatric and neonatal care protocols aligned to applicable guidelines. 2) Verify age-specific competency of staff. 3) Define special-care arrangements. 4) Assess growth, development, immunisation and nutrition. 5) Implement controls against abduction and abuse. 6) Educate families on nutrition, immunisation and safe parenting. 7) Provide adolescent-friendly services.

Evidence expectations:
Paediatric/neonatal protocols; staff competency matrix; special-care pathways; growth/development/immunisation/nutrition records; safeguarding policy and incident register; family education records; adolescent-friendly service evidence.', N'Children receive safe, age-appropriate care with safeguarding and family engagement.', N'NABH 6th Edition, COP, COP-PT-011'),
  (N'COP-PT-012', N'Procedural Sedation Safety and Monitoring', N'Control procedural sedation through consent, competent administration, independent monitoring, intra- and post-procedure monitoring, discharge criteria and rescue capability for unintended deeper sedation.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Anaesthesia; Clinical Departments; Nursing; Patient Safety
Suggested owner: Head of Anaesthesia / Sedation Lead
Trigger / frequency: Before, during and after every procedural sedation episode

Procedure / key activities:
1) Approve sedation policy and eligibility criteria. 2) Obtain and record informed consent. 3) Verify administrator competence and training. 4) Assign a monitor independent of the procedure performer. 5) Record minimum required physiological and sedation parameters. 6) Monitor and document recovery. 7) Apply approved discharge criteria. 8) Maintain equipment and trained workforce to manage deeper-than-intended sedation.

Evidence expectations:
Sedation policy; consent forms; credential/competency records; role allocation; monitoring charts; recovery records; discharge assessments; equipment checks; emergency drills and staff training.', N'Procedural sedation is administered consistently with appropriate monitoring, recovery and rescue capability.', N'NABH 6th Edition, COP, COP-PT-012'),
  (N'COP-PT-013', N'Anaesthesia Assessment, Delivery and Recovery', N'Govern anaesthesia through pre-anaesthesia and pre-induction assessment, documented planning and consent, intra-operative monitoring, post-anaesthesia monitoring, recovery transfer criteria, medication documentation, infection prevention and adverse-event review.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Anaesthesia; Operating Theatre; Nursing; Infection Prevention; Quality
Suggested owner: Head of Anaesthesia
Trigger / frequency: Every anaesthesia episode; periodic clinical audit

Procedure / key activities:
1) Complete and document pre-anaesthesia assessment and plan. 2) Perform and document pre-induction assessment. 3) Obtain informed consent. 4) Record required intra-operative physiological monitoring. 5) Monitor and document post-anaesthesia status. 6) Apply defined recovery-transfer criteria. 7) Record anaesthesia type and medications. 8) Apply infection prevention controls. 9) Record and review adverse anaesthesia events.

Evidence expectations:
Assessment and plan forms; consent; pre-induction checklist; anaesthesia charts; post-anaesthesia records; recovery transfer criteria; medication records; infection-control audit; adverse-event register and review.', N'Anaesthesia care is planned, monitored, documented and reviewed consistently and safely.', N'NABH 6th Edition, COP, COP-PT-013'),
  (N'COP-PT-014', N'Surgical Services and Operating Theatre Safety', N'Provide safe surgical services through pre-operative assessment and instructions, informed consent, wrong-site/patient/procedure prevention, operative documentation, post-operative planning, infection-control flow, theatre resources and quality assurance.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Surgery; Operating Theatre; Anaesthesia; Infection Prevention; Quality
Suggested owner: Head of Surgery / OT Manager
Trigger / frequency: Every surgical episode; scheduled theatre environment surveillance

Procedure / key activities:
1) Complete pre-operative assessment, diagnosis and instructions. 2) Obtain surgeon-led informed consent. 3) Apply patient/procedure/site verification and surgical safety checks. 4) Complete operative note before transfer from recovery. 5) Document post-operative care plan. 6) Control patient, personnel and material flow. 7) Verify theatre facilities, equipment, instruments and supplies. 8) Operate quality assurance including theatre environment surveillance.

Evidence expectations:
Pre-operative assessment; diagnosis and instructions; consent; surgical safety checklist; operative notes; post-operative plans; flow audits; equipment/instrument readiness records; QA plan; theatre environmental surveillance.', N'Surgical services are delivered safely with reliable verification, documentation, infection control and theatre readiness.', N'NABH 6th Edition, COP, COP-PT-014'),
  (N'COP-PT-015', N'Organ Transplant Programme Governance', N'Govern organ transplantation in accordance with legal requirements and ethical practice, using clinical practice guidelines, trained counselling for recipients and donors, and awareness initiatives for organ donation.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Transplant Programme; Legal/Compliance; Clinical Services; Counselling; Quality
Suggested owner: Transplant Programme Director / Medical Superintendent
Trigger / frequency: Every transplant episode; periodic legal and programme review

Procedure / key activities:
1) Maintain authorisations and legal compliance for the transplant programme. 2) Apply ethical governance and documented clinical practice guidelines. 3) Provide recipient and donor education/counselling through trained or qualified counsellors before transplantation. 4) Conduct organ-donation awareness initiatives. 5) Review programme outcomes and compliance.

Evidence expectations:
Approvals/licences; legal compliance register; ethics and clinical protocols; recipient/donor counselling records; counsellor qualifications; awareness programme records; transplant committee minutes and outcome reviews.', N'The transplant programme is legally compliant, ethical, clinically guided and supported by qualified counselling.', N'NABH 6th Edition, COP, COP-PT-015'),
  (N'COP-PT-016', N'High-Risk and Vulnerable Patient Identification and Management', N'Identify and manage patients vulnerable to morbidity/mortality, falls, pressure ulcers, deep vein thrombosis and those requiring restraints, using documented assessment, prevention, monitoring and review processes.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Services; Nursing; Patient Safety; Infection Prevention; Quality
Suggested owner: Medical Superintendent / Nursing Head
Trigger / frequency: At admission and reassessment; when clinical condition or risk changes

Procedure / key activities:
1) Define approved screening and risk-assessment tools. 2) Identify vulnerable and high-risk patients. 3) Assess fall, pressure-ulcer and DVT risks. 4) Implement individualised prevention and management plans. 5) Assess restraint need, authorisation, monitoring and discontinuation. 6) Review incidents and effectiveness of controls.

Evidence expectations:
Risk assessment tools; patient assessment records; prevention/care plans; fall and pressure-ulcer audits; DVT prophylaxis records; restraint authorisations and monitoring logs; incident trends and CAPA.', N'High-risk patients are identified promptly and receive documented, proportionate preventive and management interventions.', N'NABH 6th Edition, COP, COP-PT-016'),
  (N'COP-PT-017', N'Patient Pain Assessment and Management', N'Screen, assess and reassess pain and initiate/titrate pain-relief measures or medication according to patient need and response.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Services; Nursing; Anaesthesia/Pain Clinic; Pharmacy
Suggested owner: Clinical Department Heads / Nursing Head
Trigger / frequency: At initial assessment; periodically; after intervention or change in condition

Procedure / key activities:
1) Define pain screening and assessment tools. 2) Screen patients for pain. 3) Perform detailed assessment and periodic reassessment when pain is present. 4) Initiate appropriate non-pharmacological measures and/or medication. 5) Titrate treatment based on response. 6) Document outcomes and escalate uncontrolled pain.

Evidence expectations:
Pain policy; screening and assessment records; reassessment notes; medication and intervention records; response documentation; escalation/referral records; audit reports.', N'Patients'' pain is recognised, assessed and managed in a timely, individualised and documented manner.', N'NABH 6th Edition, COP, COP-PT-017'),
  (N'COP-PT-018', N'Rehabilitation Services Planning and Delivery', N'Provide safe, collaborative and consistent rehabilitation services aligned to organisational scope, supported by adequate space/equipment, multidisciplinary planning, functional assessment, reassessment, infection control and reviewed care pathways.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Rehabilitation; Physiotherapy; Occupational Therapy; Nursing; Infection Prevention
Suggested owner: Head of Rehabilitation Services
Trigger / frequency: At referral and throughout rehabilitation episode; periodic pathway review

Procedure / key activities:
1) Define rehabilitation scope aligned to organisational services. 2) Standardise service delivery. 3) Develop collaborative rehabilitation plans. 4) Maintain adequate space and equipment. 5) Perform and document functional assessment and reassessment. 6) Apply infection prevention and safety practices. 7) Develop, implement and periodically review care pathways.

Evidence expectations:
Service scope; referral and care plans; multidisciplinary notes; space/equipment inventory and maintenance; functional assessment records; IPC audits; approved pathways and review records.', N'Rehabilitation is coordinated, appropriately resourced, safe and guided by documented functional goals and pathways.', N'NABH 6th Edition, COP, COP-PT-018'),
  (N'COP-PT-019', N'Nutritional Risk Screening and Therapeutic Diet Management', N'Screen admitted patients for nutritional risk, assess those found at risk, collaboratively plan therapeutic diets, ensure meals follow written diet orders and educate families providing food.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Dietary/Nutrition; Clinical Services; Nursing; Food Services
Suggested owner: Head of Dietetics / Nutrition Services
Trigger / frequency: At admission; on identified nutritional risk; each diet order and meal service

Procedure / key activities:
1) Screen admitted patients for nutritional risk. 2) Complete nutritional assessment for patients identified at risk. 3) Plan therapeutic diets collaboratively with the care team. 4) Ensure food supplied follows the written diet order. 5) Educate families about dietary limitations when they provide food. 6) Monitor diet-order errors and patient feedback.

Evidence expectations:
Screening tools; nutrition assessments; therapeutic diet plans; written diet orders; meal service checks; family education records; diet-related incident and audit reports.', N'Nutritional care is risk-based, collaborative and consistent with prescribed dietary requirements.', N'NABH 6th Edition, COP, COP-PT-019'),
  (N'COP-PT-020', N'End-of-Life Care and Symptom Management', N'Provide compassionate and considerate end-of-life care through multidisciplinary involvement, legal compliance, identification of patient/family needs and appropriate symptomatic and pain-relief measures.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Services; Palliative Care; Nursing; Social Work; Legal/Compliance
Suggested owner: Medical Superintendent / Palliative Care Lead
Trigger / frequency: At identification of end-of-life care need; throughout care episode

Procedure / key activities:
1) Maintain an end-of-life care protocol aligned with legal requirements. 2) Use a multidisciplinary approach. 3) Identify and document the unique needs and preferences of patient and family. 4) Provide appropriate symptomatic treatment and pain alleviation. 5) Communicate and document care decisions and support. 6) Review care quality and family feedback.

Evidence expectations:
End-of-life policy; multidisciplinary care records; patient/family needs and preference records; consent/decision documentation; symptom and pain assessment charts; medication/intervention records; family support and feedback records.', N'End-of-life care is legally compliant, multidisciplinary, compassionate and responsive to patient and family needs.', N'NABH 6th Edition, COP, COP-PT-020'),
  (N'MOM-PT-001', N'Pharmacy Services and Medication Management Governance', N'Govern pharmacy services and medication management through approved written guidance, multidisciplinary oversight, contingency medication access and controlled communication of process changes.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Pharmacy; Clinical Governance; Nursing; Quality
Suggested owner: Chief Pharmacist / Medication Safety Officer
Trigger / frequency: Continuous; committee review and whenever process changes

Procedure / key activities:
Approve pharmacy and medication-management guidance; constitute multidisciplinary committee; review processes; maintain after-hours/stock-out supply arrangements; communicate approved changes to affected staff.

Evidence expectations:
Approved policies/SOPs; committee constitution and minutes; process reviews; after-hours/stock-out records; staff communication and acknowledgement.', N'Pharmacy services and medication management operate under controlled governance and remain safe and uninterrupted.', N'NABH 6th Edition, MOM, MOM-PT-001'),
  (N'MOM-PT-002', N'Hospital Formulary Governance', N'Develop, approve, publish, review and control the hospital formulary, including acquisition and exception pathways for non-formulary medicines.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Pharmacy; Medical Administration; Clinical Departments; Procurement
Suggested owner: Formulary Committee Chair / Chief Pharmacist
Trigger / frequency: At least annually and when clinical scope or medicine requirements change

Procedure / key activities:
Develop formulary collaboratively based on patient needs and service scope; review annually; publish current version; monitor clinician adherence; apply acquisition and non-formulary approval procedures.

Evidence expectations:
Approved formulary and version history; committee minutes; annual review record; access/publishing evidence; adherence audits; acquisition and non-formulary approvals.', N'Clinicians use a current, relevant and governed formulary.', N'NABH 6th Edition, MOM, MOM-PT-002'),
  (N'MOM-PT-003', N'Medication Storage and Inventory Control', N'Control medication storage, inventory, high-risk and emergency medication lists, segregation, availability and replenishment across the organisation.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Pharmacy; Nursing; Clinical Departments; Stores
Suggested owner: Chief Pharmacist / Nursing Head
Trigger / frequency: Continuous; routine storage and inventory checks; after use, expiry or list changes

Procedure / key activities:
Maintain clean, safe and secure storage; apply manufacturer conditions; perform inventory controls; update high-risk and emergency medication lists; store high-risk medicines in clinically appropriate locations; segregate LASA/different concentrations; replenish emergency stock.

Evidence expectations:
Storage inspection records; temperature/environment logs where applicable; inventory records; high-risk and emergency lists; segregation audits; emergency trolley/crash-cart checklists; replenishment logs.', N'Medicines are stored appropriately, controlled and available where clinically required.', N'NABH 6th Edition, MOM, MOM-PT-003'),
  (N'MOM-PT-004', N'Safe and Rational Medication Prescribing', N'Standardise rational prescribing, minimum prescription requirements, allergy/ADR checks, clinical decision support, medication reconciliation, verbal orders and prescribing audit/CAPA.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Medical Staff; Pharmacy; Nursing; Clinical Governance; IT
Suggested owner: Medical Superintendent / Chief Pharmacist
Trigger / frequency: Every prescription and care transition; periodic prescription audit

Procedure / key activities:
Adopt prescribing guidance and minimum order requirements; check allergies and prior ADRs; provide clinician decision support; reconcile medicines at transitions; control verbal orders; audit prescriptions and track corrective/preventive actions.

Evidence expectations:
Prescribing policy; prescription samples; allergy/ADR records; decision-support evidence; reconciliation forms; verbal-order logs; audit reports; CAPA records.', N'Medication prescribing is rational, complete, reconciled and subject to continuous improvement.', N'NABH 6th Edition, MOM, MOM-PT-004'),
  (N'MOM-PT-005', N'Medication Order Authorisation and Documentation', N'Control who may write medication orders and ensure orders are recorded uniformly with complete patient identifiers, legibility, date/time, signature and medication details.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Medical Records; Medical Staff; Nursing; Pharmacy
Suggested owner: Medical Superintendent / Medical Records Head
Trigger / frequency: Every medication order; on authorisation or documentation standard changes

Procedure / key activities:
Maintain authorised prescriber list; restrict order-writing permissions; define uniform order location; verify patient identity fields; require legible dated/timed signed orders with medicine, route, strength and frequency/time.

Evidence expectations:
Authorised prescriber register; access/privilege records; approved prescription format; medical-record audits; incomplete-order exception reports.', N'Medication orders are attributable, legible, complete and consistently recorded.', N'NABH 6th Edition, MOM, MOM-PT-005'),
  (N'MOM-PT-006', N'Medication Dispensing and Pharmacy Release Control', N'Operate safe dispensing, medication recall, near-expiry handling, labelling, high-risk order verification and medication-return processes.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Pharmacy; Procurement; Quality; Nursing
Suggested owner: Chief Pharmacist
Trigger / frequency: Every dispensing, recall, near-expiry identification or medication return

Procedure / key activities:
Verify prescriptions; apply dispensing checks; identify and quarantine recalled/near-expiry stock; label dispensed medicines; independently verify high-risk orders as required by policy; process returned medicines.

Evidence expectations:
Dispensing SOP; dispensing logs; recall register; near-expiry/quarantine records; labels; high-risk verification records; medication-return records.', N'Medicines released by pharmacy are appropriately verified, labelled and controlled.', N'NABH 6th Edition, MOM, MOM-PT-006'),
  (N'MOM-PT-007', N'Safe Medication Administration', N'Ensure medication administration is performed by legally permitted personnel using patient identification, order verification, preparation labelling, route/strength/timing checks, tubing safeguards, documentation and controls for self-administered or externally sourced medicines.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Nursing; Medical Staff; Pharmacy; Patient Safety
Suggested owner: Nursing Head / Medication Safety Officer
Trigger / frequency: Every medication administration and each relevant patient-supplied/self-administration event

Procedure / key activities:
Verify administrator authorisation; identify patient; check medication against order and inspect it; verify strength, route and timing; label prepared medicines; prevent tubing misconnections; document administration; govern self-administration and medicines brought from outside.

Evidence expectations:
Staff authorisation/competency records; medication administration records; patient identification audit; preparation labels; tubing safety audits; self-administration assessments; patient-supplied medication register.', N'Medication administration is safe, traceable and aligned with the authorised order.', N'NABH 6th Edition, MOM, MOM-PT-007'),
  (N'MOM-PT-008', N'Post-Medication Monitoring and Medication Safety Surveillance', N'Monitor patients after medication administration and operate a closed-loop system for capturing, reporting, analysing and acting on near misses, medication errors and adverse drug reactions.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Departments; Nursing; Pharmacy; Quality; Patient Safety
Suggested owner: Medication Safety Officer / Quality Head
Trigger / frequency: After medication administration; on event occurrence; periodic trend review

Procedure / key activities:
Define post-medication monitoring; review patient response and modify medication where appropriate; capture medication safety events; report within specified timelines; analyse trends; implement and verify CAPA.

Evidence expectations:
Monitoring charts; clinical notes; event reports; reporting timelines; medication safety database; trend analysis; CAPA and effectiveness checks.', N'Medication effects and safety events are monitored and used to improve patient safety.', N'NABH 6th Edition, MOM, MOM-PT-008'),
  (N'MOM-PT-009', N'Controlled and High-Risk Medication Governance', N'Govern the prescribing, secure storage, preparation, administration, use, recording and disposal of narcotic/psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Pharmacy; Oncology; Nuclear Medicine; Anaesthesia; Nursing; Compliance
Suggested owner: Chief Pharmacist / Department Heads
Trigger / frequency: Every prescription, preparation, administration, transfer and disposal; periodic reconciliation

Procedure / key activities:
Define authorised caregivers; secure storage; verify handling and preparation conditions; ensure qualified personnel administer chemotherapy/radio-pharmaceuticals; maintain complete usage, administration and disposal records.

Evidence expectations:
Controlled-drug registers; prescriptions; access logs; stock reconciliations; preparation records; staff qualifications; administration and disposal logs; discrepancy reports.', N'Controlled and high-risk medicines are handled securely, safely and accountably.', N'NABH 6th Edition, MOM, MOM-PT-009'),
  (N'MOM-PT-010', N'Implantable Prosthesis and Medical Device Traceability', N'Control selection, approval, use, counselling, traceability and recall of implantable prostheses and medical devices.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Surgery; Procurement; Biomedical Engineering; Pharmacy; Medical Records
Suggested owner: Medical Superintendent / Implant Coordinator
Trigger / frequency: Each device selection/use; patient counselling; recall notice or safety alert

Procedure / key activities:
Use item-specific scientific criteria and recognised approvals/guidelines; operate device-use controls; counsel patient/family; record batch and serial numbers in medical record, master logbook and discharge summary; manage recalls.

Evidence expectations:
Approved device criteria; procurement/approval records; counselling records; implant register; patient records; discharge summaries; recall notices and closure records.', N'Implantable devices are appropriately selected, traceable and subject to effective recall control.', N'NABH 6th Edition, MOM, MOM-PT-010'),
  (N'MOM-PT-011', N'Medical Supplies and Consumables Management', N'Control acquisition, safe use, storage, inventory and condition verification of medical supplies and consumables.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Stores; Procurement; Nursing; Clinical Departments; Quality
Suggested owner: Materials Manager / Stores Head
Trigger / frequency: At acquisition, receipt, storage, issue and periodic stock verification

Procedure / key activities:
Follow defined acquisition process; inspect supplies on receipt and during storage; ensure safe use; maintain clean, safe and secure storage under manufacturer conditions; apply inventory control; verify condition.

Evidence expectations:
Purchase/approval records; goods receipt inspection; storage inspection; inventory and issue registers; condition verification records; nonconformance/quarantine records.', N'Medical supplies and consumables are acquired, stored and used safely and remain fit for use.', N'NABH 6th Edition, MOM, MOM-PT-011'),
  (N'PRE-PT-001', N'Patient Rights and Responsibilities Governance', N'Define, document, communicate, protect and actively promote patient and family rights and responsibilities; provide reporting and leadership oversight for rights violations.

Practice type: Patient rights governance, staff awareness, reporting, monitoring and leadership review.
Industry: Hospitals
Business functions: Administration; Quality; Nursing; Medical Staff; Patient Relations
Suggested owner: Medical Superintendent / Quality Head
Trigger / frequency: At admission; staff induction and refreshers; on rights concern; periodic leadership review

Procedure / key activities:
Maintain approved rights/responsibilities charter; display and communicate it; train staff; operate rights-violation reporting; monitor trends and oversee corrective/preventive action.

Evidence expectations:
Approved charter; display checks; patient acknowledgements/communication records; training records; violation reports; trend analysis; leadership minutes; CAPA.', N'Patient and family rights are known, protected, promoted and subject to oversight.', N'NABH 6th Edition, PRE, PRE-PT-001'),
  (N'PRE-PT-002', N'Patient Dignity, Privacy and Individualised Rights', N'Operationalise rights relating to beliefs, values, culture, spiritual needs, dignity, privacy, protection from neglect/abuse, confidentiality, refusal, second opinions, complaints, costs, records and information-sharing preferences.

Practice type: Rights-based care and patient preference management.
Industry: Hospitals
Business functions: Clinical Departments; Nursing; Medical Records; Patient Relations; Privacy/Compliance
Suggested owner: Medical Superintendent / Department Heads
Trigger / frequency: Throughout the care episode and whenever a relevant patient request or decision arises

Procedure / key activities:
Capture and respect relevant preferences; protect dignity and privacy; prevent neglect/abuse; preserve confidentiality; support refusal and second opinions; enable complaints and records access; communicate treating doctor/care plan/progress; record information-sharing preferences.

Evidence expectations:
Patient preference records; privacy and confidentiality controls; refusal/second-opinion documentation; complaint information; records access logs; care communication records.', N'Patient rights are embedded in individualised care and respected throughout the patient journey.', N'NABH 6th Edition, PRE, PRE-PT-002'),
  (N'PRE-PT-003', N'Patient Engagement and Shared Care Planning', N'Enable patients and families to make informed decisions and participate in care planning and delivery through understandable explanations, consultation, diagnostic communication and counselling.

Practice type: Shared decision-making and patient engagement.
Industry: Hospitals
Business functions: Medical Staff; Nursing; Clinical Departments; Quality
Suggested owner: Treating Consultant / Clinical Department Head
Trigger / frequency: At care planning, changes to plan/condition, test result communication and counselling points

Procedure / key activities:
Explain proposed care, risks, benefits, alternatives, expected results and complications; prepare and modify care plans in consultation; communicate diagnosis and test results; explain condition changes promptly; provide multidisciplinary counselling when appropriate.

Evidence expectations:
Care plan records; discussion/communication notes; test-result communication records; counselling records; patient/family participation evidence.', N'Patients and families are meaningfully involved in informed care decisions.', N'NABH 6th Edition, PRE, PRE-PT-003'),
  (N'PRE-PT-004', N'Informed Consent Management', N'Obtain valid informed consent for applicable care and procedures in accordance with statutory requirements, appropriate decision-maker rules and the required content and consent-giver controls.

Practice type: Consent governance and procedural consent assurance.
Industry: Hospitals
Business functions: Medical Staff; Nursing; Legal/Compliance; Medical Records
Suggested owner: Medical Superintendent / Clinical Governance Head
Trigger / frequency: Before each intervention or care activity requiring informed consent

Procedure / key activities:
Identify when consent is required; use approved forms/processes; verify authorised consent giver including incapacity scenarios; explain procedure, risks, benefits, alternatives and performer in understandable language; ensure consent is taken by the person performing the procedure; audit statutory compliance.

Evidence expectations:
Consent policy; approved forms; consent records; decision-maker authorisation records; patient information materials; audit results.', N'Consent is informed, appropriately authorised, compliant and traceable.', N'NABH 6th Edition, PRE, PRE-PT-004'),
  (N'PRE-PT-005', N'Patient and Family Health Education', N'Provide individualised, understandable education on healthcare needs, medicines, food-drug interactions, diet, immunisation, pain, disease, complications, prevention and infection prevention; identify and address special learning needs.

Practice type: Patient education and health literacy.
Industry: Hospitals
Business functions: Clinical Departments; Nursing; Pharmacy; Dietetics; Infection Control; Patient Education
Suggested owner: Nursing Head / Patient Education Coordinator
Trigger / frequency: At diagnosis, treatment initiation, discharge and relevant changes in care

Procedure / key activities:
Assess language, format and special learning needs; deliver and document tailored education; cover relevant medication and health topics; confirm understanding using approved methods; coordinate multidisciplinary education.

Evidence expectations:
Education materials; language/format versions; patient education records; special-needs assessment; teach-back or understanding records; discharge education records.', N'Patients and families receive understandable, relevant education to support safe self-care.', N'NABH 6th Edition, PRE, PRE-PT-005'),
  (N'PRE-PT-006', N'Patient Cost Transparency and Tariff Communication', N'Communicate pricing policies and relevant tariffs across care settings, explain expected costs and disclose financial implications arising from care-plan changes.

Practice type: Patient financial information and transparency.
Industry: Hospitals
Business functions: Billing; Finance; Patient Relations; Clinical Departments
Suggested owner: Finance Head / Patient Relations Head
Trigger / frequency: At registration/admission, before relevant services and whenever the care plan changes

Procedure / key activities:
Make pricing policy known for outpatient, emergency, ICU and inpatient settings; make relevant tariff lists accessible; explain expected costs; communicate financial implications of care-plan changes.

Evidence expectations:
Approved pricing policy; tariff lists; display/accessibility evidence; cost estimates; patient communication/acknowledgement records; revised estimates.', N'Patients and families receive clear and timely information on expected treatment costs.', N'NABH 6th Edition, PRE, PRE-PT-006'),
  (N'PRE-PT-007', N'Patient Feedback, Experience and Complaint Redressal', N'Capture patient satisfaction and experience, communicate feedback/complaint channels, redress complaints, analyse inputs within defined timelines and drive corrective/preventive action.

Practice type: Patient experience measurement and grievance redressal.
Industry: Hospitals
Business functions: Quality; Patient Relations; Grievance Cell; Clinical Departments
Suggested owner: Quality Head / Patient Relations Head
Trigger / frequency: Continuously; on receipt of feedback/complaint; within defined review and redressal timelines

Procedure / key activities:
Operate feedback and experience capture mechanisms; publish complaint channels; register and redress complaints; review and analyse within defined time frames; implement CAPA where appropriate; monitor closure and trends.

Evidence expectations:
Feedback forms/platform reports; PREM records; complaint register; redressal records; analysis reports; timelines; CAPA and effectiveness checks.', N'Patient experience is measured and complaints are resolved through a closed-loop process.', N'NABH 6th Edition, PRE, PRE-PT-007'),
  (N'PRE-PT-008', N'Patient-Centred Communication', N'Ensure effective routine and enhanced communication with patients and families, identify situations requiring enhanced communication, prevent unacceptable communication and monitor implementation.

Practice type: Patient-centred communication assurance.
Industry: Hospitals
Business functions: Medical Staff; Nursing; Patient Relations; Quality; Clinical Departments
Suggested owner: Medical Superintendent / Quality Head
Trigger / frequency: At every relevant patient interaction; when enhanced communication situations arise; periodic monitoring

Procedure / key activities:
Define communication expectations; identify enhanced-communication scenarios; equip relevant staff; conduct and document effective communication; define unacceptable communication in policy; monitor and review implementation.

Evidence expectations:
Communication policy; staff training; patient communication records; enhanced communication triggers/guidance; complaints/incidents; monitoring and review reports.', N'Patient and family communication is effective, appropriate and continuously reviewed.', N'NABH 6th Edition, PRE, PRE-PT-008'),
  (N'IPC-PT-001', N'IPC Programme Governance and Risk Assessment', N'Govern the documented, coordinated IPC programme, identify high-risk activities, conduct programme review and coordinate committee/team oversight.

Practice type: Governance and programme assurance
Industry: Hospitals
Business functions: Infection Prevention and Control; Quality; Clinical Departments; Administration
Suggested owner: IPC Officer / Infection Control Committee
Trigger / frequency: Annual programme review; periodic risk assessment; committee/team cycle

Procedure / key activities:
Maintain programme and risk assessment; identify high-risk activities; maintain written guidance; conduct annual review using an IPC assessment tool; operate multidisciplinary committee and IPC team; designate IPC officer and nurses; coordinate community IEC and outbreak participation.

Evidence expectations:
Approved IPC programme; risk assessments; high-risk activity register; written guidance; annual review; assessment tool results; committee minutes; team/role designation; community IEC and outbreak participation records.', N'A coordinated IPC programme is governed, reviewed and implemented across the organisation.', N'NABH 6th Edition, IPC, IPC-PT-001'),
  (N'IPC-PT-002', N'IPC Resources, Facilities and Personal Protective Equipment', N'Ensure IPC has appropriate funding, supplies, hand-hygiene infrastructure, isolation facilities and engineering controls.

Practice type: Resource and infrastructure readiness
Industry: Hospitals
Business functions: Administration; Finance; Procurement; Engineering; Nursing; Infection Control
Suggested owner: Management / IPC Officer
Trigger / frequency: Budget cycle; routine availability checks; replenishment and facility inspections

Procedure / key activities:
Allocate annual budget; assess and provide PPE, soaps and disinfectants; maintain accessible hand-hygiene facilities in patient-care areas; provide isolation/barrier nursing facilities; maintain appropriate engineering controls.

Evidence expectations:
Approved budget; procurement and stock records; PPE availability/use audits; hand-hygiene facility inspections; isolation facility records; engineering-control inspection and maintenance records.', N'IPC resources and facilities remain adequate and available.', N'NABH 6th Edition, IPC, IPC-PT-002'),
  (N'IPC-PT-003', N'Clinical Infection Prevention Practices and Antimicrobial Stewardship', N'Implement standard, hand-hygiene, transmission-based, injection and infusion precautions, supported by antimicrobial policy and stewardship.

Practice type: Clinical IPC practice
Industry: Hospitals
Business functions: Medical Staff; Nursing; Pharmacy; Microbiology; Infection Control
Suggested owner: IPC Officer / Antimicrobial Stewardship Lead
Trigger / frequency: Every relevant clinical encounter; continuous monitoring; policy review cycle

Procedure / key activities:
Implement standard and transmission-based precautions; follow hand-hygiene guidance; follow safe injection/infusion practices; establish and document antimicrobial usage policy; implement stewardship and monitor antimicrobial use.

Evidence expectations:
Policies and protocols; hand-hygiene audits; clinical practice observations; injection/infusion audits; antimicrobial policy; antimicrobial-use reports; stewardship meeting records and interventions.', N'Clinical IPC precautions and antimicrobial stewardship are consistently implemented.', N'NABH 6th Edition, IPC, IPC-PT-003'),
  (N'IPC-PT-004', N'Support Services Infection Prevention and Control', N'Control infection risks in engineering, construction/renovation, housekeeping, biomedical waste, laundry/linen and kitchen services.

Practice type: Support-services IPC
Industry: Hospitals
Business functions: Engineering; Facilities; Housekeeping; BMW Management; Laundry; Dietary/Kitchen; Infection Control
Suggested owner: Facilities Head / IPC Officer
Trigger / frequency: Routine service monitoring; before and during construction/renovation; waste and service-cycle checks

Procedure / key activities:
Maintain engineering controls; implement construction/renovation infection-risk plan; follow housekeeping procedures; handle BMW safely; follow laundry and linen processes; implement kitchen sanitation and food-handling practices.

Evidence expectations:
Engineering controls records; construction risk plan and permits; housekeeping checklists; BMW manifests and audits; laundry/linen records; kitchen sanitation and food-safety checklists.', N'Support services control infection risks through defined and monitored practices.', N'NABH 6th Edition, IPC, IPC-PT-004'),
  (N'IPC-PT-005', N'Healthcare-Associated Infection Prevention Bundles', N'Implement prevention actions for catheter-associated urinary tract infection, ventilator-associated pneumonia, central-line-associated bloodstream infection and surgical-site infection.

Practice type: HAI prevention and clinical bundles
Industry: Hospitals
Business functions: Medical; Nursing; ICU; Operating Theatre; Infection Control
Suggested owner: Clinical Department Heads / IPC Officer
Trigger / frequency: At insertion, during device use, perioperative care and defined clinical review points

Procedure / key activities:
Implement evidence-based prevention processes for urinary catheters, ventilators, central lines and surgical sites; assign responsibilities; monitor adherence and outcomes.

Evidence expectations:
Approved prevention bundles; insertion and maintenance checklists; device-day and procedure records; compliance audits; HAI outcome reports; corrective action records.', N'HAI risks are addressed through consistent prevention practices and monitoring.', N'NABH 6th Edition, IPC, IPC-PT-005'),
  (N'IPC-PT-006', N'IPC Surveillance, Outbreak Management and Improvement', N'Collect, verify, analyse and communicate IPC surveillance data and use it to control outbreaks and drive corrective/preventive action.

Practice type: Surveillance and infection intelligence
Industry: Hospitals
Business functions: Infection Control; Microbiology; Quality; Clinical Departments; Housekeeping
Suggested owner: IPC Officer / Surveillance Coordinator
Trigger / frequency: Continuous surveillance; regular data verification and feedback; outbreak-triggered response

Procedure / key activities:
Track infection risks, rates and trends; focus on high-risk activities; monitor hand-hygiene compliance, multidrug-resistant organisms and housekeeping effectiveness; verify data; provide feedback; identify/control outbreaks; analyse data and implement CAPA.

Evidence expectations:
Surveillance definitions and datasets; verification logs; HAI and MDRO reports; hand-hygiene and housekeeping surveillance; feedback records; outbreak investigation and control records; CAPA and effectiveness reviews.', N'Reliable surveillance informs timely outbreak control and continuous IPC improvement.', N'NABH 6th Edition, IPC, IPC-PT-006'),
  (N'IPC-PT-007', N'Sterilisation, Disinfection and Device Reprocessing', N'Control the full sterilisation/reprocessing cycle through adequate zoning, written procedures, validation and breakdown recall.

Practice type: Sterile services and reprocessing assurance
Industry: Hospitals
Business functions: CSSD; Operating Theatre; Biomedical Engineering; Infection Control
Suggested owner: CSSD Head / IPC Officer
Trigger / frequency: Each reprocessing cycle; scheduled validation; immediately on system breakdown

Procedure / key activities:
Maintain adequate space and zoning; follow written cleaning, packing, disinfection/sterilisation, storage and issue guidance; reprocess devices per guidance; perform and document validation tests; activate recall procedure when sterilisation system breakdown is identified.

Evidence expectations:
CSSD layout and zoning; SOPs; batch/cycle records; traceability logs; validation test reports; maintenance and breakdown records; recall and affected-item traceability records.', N'Reprocessed items are safe, validated, traceable and subject to controlled recall when required.', N'NABH 6th Edition, IPC, IPC-PT-007'),
  (N'IPC-PT-008', N'Occupational Infection Prevention and Staff Exposure Management', N'Reduce staff infection risk through occupational health practices, immunisation, work restrictions, exposure prevention and post-exposure prophylaxis.

Practice type: Occupational health and staff safety
Industry: Hospitals
Business functions: Occupational Health; Human Resources; Nursing; Infection Control
Suggested owner: Occupational Health Lead / IPC Officer
Trigger / frequency: Pre-placement and periodic occupational health activities; immunisation schedule; immediately after exposure or transmissible infection identification

Procedure / key activities:
Implement written occupational health and safety practices; operate staff immunisation policy; apply work restrictions for transmissible infections; prevent blood/body-fluid exposure; provide appropriate post-exposure prophylaxis.

Evidence expectations:
Occupational health policy; staff immunisation records; fitness/work restriction records; exposure incident reports; exposure prevention audits; PEP assessment and administration records.', N'Staff are protected through preventive controls and timely response to occupational infection risks.', N'NABH 6th Edition, IPC, IPC-PT-008'),
  (N'PSQ-PT-001', N'Patient Safety Programme Governance', N'Establish and operate an organisation-wide patient safety programme with multidisciplinary governance, defined coordination, incident coverage, proactive risk analysis, annual review and adoption of applicable safety goals.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Patient Safety; Clinical Governance; Risk Management
Suggested owner: Patient Safety Officer / Quality Head
Trigger / frequency: At establishment; ongoing operation; annual review; when safety goals or risk profile change

Procedure / key activities:
1) Constitute multidisciplinary safety committee. 2) Define programme scope and incident coverage from no-harm through sentinel events. 3) Designate patient safety officer(s). 4) Perform proactive risk analysis and track improvements. 5) Review and update annually. 6) Assess and implement applicable national/international goals and frameworks.

Evidence expectations:
Approved programme; committee constitution/minutes; officer designation; risk assessments; improvement records; annual review; framework adoption evidence.', N'A governed and periodically reviewed patient safety programme is implemented across the organisation.', N'NABH 6th Edition, PSQ, PSQ-PT-001'),
  (N'PSQ-PT-002', N'Quality Improvement Programme Management', N'Maintain a multidisciplinary quality improvement programme with defined scope, coordination, periodic review, audits and nursing quality monitoring.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Quality Improvement; Clinical Governance; Nursing
Suggested owner: Quality Head / Quality Improvement Coordinator
Trigger / frequency: Ongoing; predefined review intervals; annual programme review; regular audits

Procedure / key activities:
1) Constitute multidisciplinary committee. 2) Define programme scope. 3) Designate coordinator. 4) Review performance and identify improvement opportunities at predefined intervals. 5) Update programme annually. 6) Conduct regular audits. 7) Monitor and improve nursing care quality.

Evidence expectations:
Programme document; committee records; coordinator designation; review calendar/minutes; audit reports; nursing quality monitoring records.', N'A structured quality improvement and continuous monitoring programme operates across clinical and nursing services.', N'NABH 6th Edition, PSQ, PSQ-PT-002'),
  (N'PSQ-PT-003', N'Quality Indicator and Performance Monitoring', N'Identify, monitor, verify and analyse clinical, IPC, managerial and patient safety indicators; implement, evaluate and communicate resulting improvements.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Quality; Clinical Departments; IPC; Patient Safety; Management
Suggested owner: Quality Head / Quality Team
Trigger / frequency: Indicator monitoring cycle; regular data verification; periodic analysis and feedback

Procedure / key activities:
1) Define indicator set by domain. 2) Assign data owners and sources. 3) Monitor indicators. 4) Verify data. 5) Analyse trends and improvement opportunities. 6) Implement and evaluate improvements. 7) Communicate care/service feedback to staff.

Evidence expectations:
Indicator dictionary; data collection records; verification logs; analysis reports; improvement plans and evaluations; staff communication records.', N'Reliable indicator data is converted into evaluated improvements and communicated learning.', N'NABH 6th Edition, PSQ, PSQ-PT-003'),
  (N'PSQ-PT-004', N'Quality Improvement Projects and Patient-Reported Outcomes', N'Run quality improvement projects using suitable analytical, managerial and statistical tools, covering patient care and hospital operations, and capture patient-reported outcome measures.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Quality Improvement; Clinical Departments; Operations; Patient Experience
Suggested owner: Quality Head / Project Sponsor
Trigger / frequency: Project lifecycle; periodic portfolio review; patient-reported outcome collection as defined by organisation

Procedure / key activities:
1) Select and approve projects. 2) Define patient-care and operational scope, including cost and efficiency impact. 3) Select appropriate tools. 4) Capture patient-reported outcome measures through an established mechanism. 5) Evaluate project outcomes and retain evidence.

Evidence expectations:
Project charters; baseline and follow-up data; tool outputs; outcome reports; PROM instruments and records; project closure reviews.', N'Improvement projects use appropriate tools and include patient-reported outcome information.', N'NABH 6th Edition, PSQ, PSQ-PT-004'),
  (N'PSQ-PT-005', N'Clinical Audit Management', N'Plan and conduct clinical audits with defined parameters, participation by medical and nursing staff, protection of anonymity, documentation and remedial action.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Governance; Medical Services; Nursing; Quality
Suggested owner: Clinical Audit Lead / Quality Head
Trigger / frequency: Defined audit programme; each audit cycle; follow-up of remedial actions

Procedure / key activities:
1) Define audit parameters. 2) Schedule and conduct clinical audits. 3) Ensure medical and nursing participation. 4) protect patient and staff anonymity. 5) Document findings. 6) Implement and track remedial measures.

Evidence expectations:
Audit programme; audit criteria; participation records; anonymised workpapers; reports; action plans; closure evidence.', N'Clinical audit is used systematically to improve patient care while protecting anonymity.', N'NABH 6th Edition, PSQ, PSQ-PT-005'),
  (N'PSQ-PT-006', N'Management Support for Patient Safety and Quality', N'Demonstrate management support through safety culture, leadership awareness, departmental involvement, budget allocation, performance targets and use of workforce feedback.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Executive Management; Clinical Governance; HR; Quality
Suggested owner: CEO / Medical Superintendent / Quality Head
Trigger / frequency: Annual budget and target-setting cycle; periodic leadership review; workforce feedback cycle

Procedure / key activities:
1) Promote a culture of safety. 2) Brief leaders on programme intent and implementation. 3) Involve departmental leaders. 4) earmark annual budget. 5) Identify performance improvement targets. 6) use workforce feedback to improve the programme.

Evidence expectations:
Leadership communications; departmental meeting records; budget approvals; performance targets; workforce feedback and resulting programme changes.', N'Management provides visible governance, resources and feedback-led improvement support.', N'NABH 6th Edition, PSQ, PSQ-PT-006'),
  (N'PSQ-PT-007', N'Incident Management and Organisational Learning', N'Operate an incident management system covering sentinel event identification, incident analysis, corrective/preventive action, risk-system integration and stakeholder communication.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Patient Safety; Risk Management; Clinical Departments; Quality
Suggested owner: Patient Safety Officer / Risk Manager
Trigger / frequency: Each incident/near miss/adverse event/sentinel event; periodic trend review

Procedure / key activities:
1) Operate incident reporting and management system. 2) Identify sentinel events. 3) Analyse incidents. 4) Determine and implement corrective/preventive actions. 5) transfer identified risks into the risk management system. 6) Inform relevant stakeholders through the defined process.

Evidence expectations:
Incident reports/register; sentinel event criteria and logs; investigation/RCA records; CAPA tracker; risk register links; stakeholder communication records.', N'Incidents are reported, analysed and translated into corrective action, risk treatment and appropriate communication.', N'NABH 6th Edition, PSQ, PSQ-PT-007'),
  (N'ROM-PT-001', N'Governance Structure and Board Effectiveness', N'Define governing authority, roles, responsibilities, appointment powers, oversight and performance monitoring.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Board / Governing Body; Corporate Governance; Hospital Administration
Suggested owner: Governing Body / Board Secretary
Trigger / frequency: At establishment and change; scheduled governance review

Procedure / key activities:
1) Identify the governing entity and document its composition and responsibilities. 2) Define approval and appointment authorities. 3) Approve vision, mission, values, plans and budget. 4) Monitor organisational performance against mission. 5) Review governance effectiveness and communicate relevant performance information.

Evidence expectations:
Governance charter; role and responsibility matrix; approved vision/mission/values; approved strategic and operational plans; annual budget; minutes; performance dashboards; public disclosures.', N'Governance responsibilities are clear, exercised and evidenced; organisational performance is overseen.', N'NABH 6th Edition, ROM, ROM-PT-001'),
  (N'ROM-PT-002', N'Ethical Management and Organisational Transparency', N'Establish an ethical management framework and transparent organisational disclosures.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Corporate Governance; Ethics Committee; Legal; Compliance; Communications
Suggested owner: Governing Body / Chief Executive
Trigger / frequency: At establishment; on material change; periodic review

Procedure / key activities:
1) Approve the ethical management framework. 2) Define processes for ethical issues, dilemmas and concerns. 3) Establish escalation and decision records. 4) Disclose ownership. 5) Ensure affiliations and accreditations are represented accurately.

Evidence expectations:
Approved ethical framework; ethics policies and procedures; case and escalation records; ownership disclosure; affiliation and accreditation records; website and public communication samples.', N'Ethical matters are managed through defined processes and organisational disclosures are honest.', N'NABH 6th Edition, ROM, ROM-PT-002'),
  (N'ROM-PT-003', N'Environmental, Social and Financial Sustainability', N'Govern sustainability through environmental, social and economic measures relevant to the hospital and community.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Governance; Sustainability / ESG; Facilities; HR; Procurement; Finance
Suggested owner: Governing Body / Chief Executive
Trigger / frequency: Annual sustainability planning and review; ongoing initiatives

Procedure / key activities:
1) Define sustainability priorities covering ESG. 2) Implement energy-efficiency and environmentally friendly initiatives. 3) Address social responsibility and staff well-being. 4) Apply sustainable procurement practices. 5) Encourage common/public transport use. 6) Monitor financial sustainability while balancing healthcare delivery.

Evidence expectations:
ESG/sustainability programme; energy and environmental initiative records; social responsibility reports; staff well-being initiatives; procurement criteria and records; employee transport communications; financial plans and reviews.', N'Environmental, social and financial sustainability considerations are addressed in hospital governance and operations.', N'NABH 6th Edition, ROM, ROM-PT-003'),
  (N'ROM-PT-004', N'Executive Leadership and Regulatory Accountability', N'Ensure the organisation is led by a suitably qualified leader with defined accountability, supported by effective leadership across services and departments.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Hospital Administration; Human Resources; Legal; Compliance; Department Heads
Suggested owner: Governing Body / Chief Executive
Trigger / frequency: At appointment; on role change; periodic performance review

Procedure / key activities:
1) Define the head-of-organisation role and required qualifications/experience. 2) Verify credentials and experience. 3) Assign responsibility for applicable legal and regulatory compliance. 4) Appoint or participate in recruitment of department leaders. 5) Ensure leadership coverage for every programme, service, site and department. 6) Review leader effectiveness.

Evidence expectations:
Role description; qualification and experience records; compliance accountability matrix; recruitment and appointment records; organisational chart; departmental leadership assignments; performance review records.', N'The organisation has accountable executive leadership and effective leadership coverage.', N'NABH 6th Edition, ROM, ROM-PT-004'),
  (N'ROM-PT-005', N'Strategic and Operational Planning and Performance', N'Translate organisational vision, mission and values into stakeholder-informed plans, annual budgets, measurable service standards and coordinated execution.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Strategy; Finance; Hospital Administration; Department Heads; Committees
Suggested owner: Chief Executive / Planning Head
Trigger / frequency: Annual planning and budgeting cycle; periodic progress and committee review

Procedure / key activities:
1) Consult stakeholders and prepare long- and short-term strategic/operational plans. 2) Align goals with vision, mission and values. 3) Coordinate departments and external agencies. 4) Monitor progress against goals. 5) Prepare annual activity plans and budgets. 6) Define measurable service standards and monitor them. 7) Review committee effectiveness. 8) Maintain change-management systems and processes.

Evidence expectations:
Approved strategic and operational plans; stakeholder consultation records; annual plans and budgets; coordination minutes; progress reports; service standards and KPI reports; committee terms of reference and effectiveness reviews; change-management policy/process and change records.', N'Plans, budgets, service standards and change arrangements guide coordinated organisational performance.', N'NABH 6th Edition, ROM, ROM-PT-005'),
  (N'ROM-PT-006', N'Patient Safety, Risk Management and Outsourced Service Oversight', N'Embed proactive risk management and patient safety into governance, integrate risk with quality and strategy, and oversee outsourced service performance.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Governance; Quality; Risk Management; Procurement; Legal; Contract Management
Suggested owner: Chief Executive / Quality and Risk Head
Trigger / frequency: Ongoing; scheduled risk and outsourced-service reviews; on service/contract change

Procedure / key activities:
1) Establish proactive organisation-wide risk management. 2) Allocate resources for risk assessment and reduction. 3) Integrate quality improvement, risk management and strategic planning. 4) Implement internal and external reporting for system/process failures. 5) Ensure documented agreements for all outsourced services with service parameters. 6) Monitor outsourced service quality and implement improvements.

Evidence expectations:
Risk policy and register; risk assessments and treatment plans; resource approvals; integrated plans; incident/failure reporting procedures and records; outsourced service agreements and SLAs; vendor performance reviews; corrective action records.', N'Patient safety and risk management are integral to management, and outsourced services are contractually defined and monitored.', N'NABH 6th Edition, ROM, ROM-PT-006'),
  (N'FMS-PT-001', N'Facility Safety, Accessibility and Inspection Governance', N'Maintain a safe and secure physical environment through safety devices, accessible facilities, routine inspections and pre-project risk assessment.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Facilities; Engineering; Safety; Hospital Administration
Suggested owner: Facility Manager / Safety Officer
Trigger / frequency: Monthly safety rounds; before construction/renovation/expansion; ongoing

Procedure / key activities:
1) Install and periodically inspect patient-safety devices and infrastructure. 2) Provide facilities for people with disabilities. 3) Conduct at least monthly facility safety rounds. 4) Document findings and track corrective/preventive actions. 5) Complete risk assessment before construction, renovation or expansion.

Evidence expectations:
Safety device register and inspection records; accessibility audit; monthly round schedule/reports; CAPA records; pre-project risk assessments and approvals.', N'Facility hazards are identified and addressed, accessibility is provided and facility changes are risk-assessed.', N'NABH 6th Edition, FMS, FMS-PT-001'),
  (N'FMS-PT-002', N'Facility Planning, Utilities and Environmental Sustainability', N'Plan facilities and space to match services, maintain statutory drawings and signage, ensure continuous utility availability and test backup sources.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Facilities; Engineering; Utilities; Planning; Administration
Suggested owner: Facility Manager / Engineering Head
Trigger / frequency: Annual facility planning; continuous utility monitoring; backup-source tests at defined frequency

Procedure / key activities:
1) Match facilities and space to scope of services. 2) Maintain statutory as-built and updated drawings. 3) Provide understandable internal/external signage. 4) Maintain round-the-clock potable water and electricity. 5) Provide alternate sources for water and electricity. 6) Test alternate sources at a predefined frequency.

Evidence expectations:
Space planning and service-capacity records; statutory drawings; signage inventory/audit; water quality and availability records; electrical supply records; backup source register; generator/water backup test logs.', N'Facilities are planned, understandable to users and supported by reliable primary and alternate utilities.', N'NABH 6th Edition, FMS, FMS-PT-002'),
  (N'FMS-PT-003', N'Physical Security, Structural and Hazardous Material Safety', N'Plan security zoning and access, incorporate structural safety, audit electrical safety and control unused and hazardous materials and spills.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Security; Facilities; Engineering; Safety; Biomedical; Environment Health & Safety
Suggested owner: Safety Officer / Facility Head
Trigger / frequency: At facility design/change; periodic electrical audits; ongoing hazardous material control; on spill event

Procedure / key activities:
1) Identify high-security areas and define role-based access arrangements. 2) Consider structural safety in new and existing facility planning/replanning/retrofitting. 3) Conduct electrical safety audits. 4) Identify and dispose of unused materials under a defined procedure. 5) Identify hazardous materials and ensure safe use. 6) Implement spill-management arrangements when spills occur.

Evidence expectations:
Security zoning and access plans; structural safety assessments; electrical audit reports; unused-material procedure and disposal records; hazardous material inventory/SDS; spill response plan, incident and drill records.', N'Physical security, structural integrity, electrical safety and hazardous-material risks are systematically controlled.', N'NABH 6th Edition, FMS, FMS-PT-003'),
  (N'FMS-PT-004', N'Facility Engineering and Utility Equipment Management', N'Plan, inventory, maintain, inspect, test and replace facility engineering and utility equipment with competent personnel and emergency maintenance coverage.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Facilities; Engineering; Utilities; Maintenance; Procurement
Suggested owner: Engineering Head
Trigger / frequency: Annual planning; scheduled preventive maintenance; breakdown events; continuous emergency coverage

Procedure / key activities:
1) Plan utility/engineering equipment against service and strategic plans. 2) Maintain inventory and logs. 3) Implement preventive and breakdown maintenance plans. 4) Inspect and calibrate equipment where applicable. 5) Ensure competent operating and maintenance personnel. 6) Keep maintenance staff contactable 24x7 for emergency repairs. 7) Monitor critical equipment downtime and corrective actions. 8) Maintain written replacement and disposal guidance.

Evidence expectations:
Equipment master and logs; maintenance plans and work orders; inspection/calibration reports; competence records; emergency contact roster; breakdown and downtime reports; corrective action records; replacement/disposal guidance.', N'Utility and engineering equipment remains fit for purpose, maintained and supported by competent staff and responsive repairs.', N'NABH 6th Edition, FMS, FMS-PT-004'),
  (N'FMS-PT-005', N'Medical Equipment Lifecycle and Safety Management', N'Manage medical equipment from planning and inventory through maintenance, calibration, competence, adverse-event/recall monitoring and replacement/disposal.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Biomedical Engineering; Clinical Engineering; Procurement; Clinical Departments; Quality
Suggested owner: Biomedical Engineering Head
Trigger / frequency: Annual planning; scheduled maintenance/calibration; ongoing adverse-event and recall monitoring; breakdown events

Procedure / key activities:
1) Plan medical equipment to match services and strategy. 2) Maintain inventory and logs. 3) Implement preventive and breakdown maintenance plans. 4) Inspect and calibrate equipment periodically. 5) Ensure qualified and trained operators/maintainers. 6) Maintain replacement and disposal guidance. 7) Monitor adverse events and recall hazard notices. 8) Monitor critical equipment breakdown downtime and corrective actions.

Evidence expectations:
Medical equipment inventory; equipment files/logs; maintenance plans and work orders; inspection/calibration certificates; training/competency records; adverse-event reports; recall/hazard notice register; breakdown/downtime and CAPA records; replacement/disposal records.', N'Medical equipment is appropriately selected, maintained, safely operated and monitored throughout its lifecycle.', N'NABH 6th Edition, FMS, FMS-PT-005'),
  (N'FMS-PT-006', N'Medical Gas, Vacuum and Compressed-Air System Safety', N'Govern procurement, handling, storage, distribution, use, replenishment, maintenance, backup and testing of medical gas, vacuum and compressed-air systems.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Engineering; Medical Gas Committee; Procurement; Clinical Departments; Safety
Suggested owner: Engineering Head / Medical Gas System In-charge
Trigger / frequency: Ongoing; scheduled inspection/testing/maintenance; on primary supply failure

Procedure / key activities:
1) Maintain written lifecycle guidance for medical gases. 2) Ensure safe handling, storage, distribution and use. 3) Maintain operational, inspection, testing and maintenance plans for piped gas, compressed air and vacuum. 4) Provide and activate alternate sources on failure. 5) Regularly test alternate sources.

Evidence expectations:
Approved medical gas procedures; procurement/storage/distribution records; cylinder and pipeline inventories; maintenance and test logs; alarm records; backup source register; failure/activation records; staff training.', N'Medical gas and related systems are safely managed, maintained and resilient to primary supply failure.', N'NABH 6th Edition, FMS, FMS-PT-006'),
  (N'FMS-PT-007', N'Fire and Non-Fire Emergency Preparedness', N'Maintain fire and non-fire emergency plans, detection/containment/evacuation provisions, exit plans, drills and fire-system maintenance.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Fire & Safety; Facilities; Security; Disaster Management; Hospital Administration
Suggested owner: Fire & Safety Officer / Emergency Preparedness Committee
Trigger / frequency: Annual plan review; mock drills at least twice yearly; scheduled fire-system maintenance

Procedure / key activities:
1) Maintain fire detection, abatement, containment and evacuation plans/provisions. 2) Maintain plans for identification and management of non-fire emergencies. 3) Document and display emergency exit plans. 4) Conduct mock drills at least twice annually. 5) Maintain fire-related equipment and infrastructure under a maintenance plan.

Evidence expectations:
Fire and non-fire disaster plans; evacuation maps and displayed exit plans; fire system inventory; maintenance records; drill calendar, attendance and evaluation; corrective action plans; emergency response training records.', N'The hospital is prepared to detect, contain and respond to fire and non-fire emergencies.', N'NABH 6th Edition, FMS, FMS-PT-007'),
  (N'HRM-PT-001', N'Human Resource Planning and Workforce Establishment', N'Plan workforce numbers, skill mix, roles, reporting lines and contingency arrangements to meet current and future patient-care needs.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: HR Planning; Workforce Planning; Department Heads
Suggested owner: HR Head / Chief Executive
Trigger / frequency: Annual workforce plan; on service change; shortage contingency activation

Procedure / key activities:
Assess service demand and staffing requirements; define job specifications/descriptions and reporting relationships; maintain adequate staffing mix; prepare short- and long-term shortage plans; conduct exit interviews and analyse trends.

Evidence expectations:
Workforce plan; sanctioned positions; staffing rosters; skill-mix analysis; job descriptions; organisation charts; contingency plans; exit interview records.', N'Workforce capacity and capability are planned, monitored and adjusted to service needs.', N'NABH 6th Edition, HRM, HRM-PT-001'),
  (N'HRM-PT-002', N'Staff Recruitment, Screening and Conduct', N'Apply a consistent recruitment process with documented guidance, pre-employment health checks, background checks, code of conduct and HR administration.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Recruitment; HR Operations; Occupational Health; Compliance
Suggested owner: HR Head
Trigger / frequency: Each recruitment; before joining; on policy change

Procedure / key activities:
Maintain recruitment guidance; screen and select candidates; conduct background checks and pre-employment medical examinations; define and communicate code of conduct; maintain HR administrative procedures.

Evidence expectations:
Recruitment policy; requisitions; interview/selection records; background verification; medical examination records; signed code of conduct; HR procedures.', N'Staff are recruited through a defined, documented and appropriately screened process.', N'NABH 6th Edition, HRM, HRM-PT-002'),
  (N'HRM-PT-003', N'Staff Induction and Organisational Orientation', N'Provide joining-time induction covering organisational values, staff/patient rights, safety, CPR, IPC, service standards, administration, unit procedures and information systems.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: HR; Training; Quality; IT; Infection Control; Department Heads
Suggested owner: HR Head / Training Coordinator
Trigger / frequency: At joining; before independent duties where applicable

Procedure / key activities:
Deliver and record induction; cover all required topics; orient staff to their unit policies and procedures; train on information systems, security, use and management; track completion and gaps.

Evidence expectations:
Induction policy and checklist; training calendar; attendance; competency checks; induction completion records; training materials.', N'New staff receive structured induction relevant to organisational and role-specific responsibilities.', N'NABH 6th Edition, HRM, HRM-PT-003'),
  (N'HRM-PT-004', N'Professional Training and Development', N'Maintain an ongoing staff training and development programme, including training records, role-change/new-equipment training, feedback, effectiveness evaluation and continuing professional development.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: HR; Learning & Development; Department Heads
Suggested owner: HR Head / Training Head
Trigger / frequency: Annual training plan; role or equipment change; periodic review

Procedure / key activities:
Approve training policy; identify training needs; maintain records; trigger training for changed responsibilities/new equipment; collect feedback; evaluate effectiveness; support continuing professional development.

Evidence expectations:
Training policy; needs analysis; annual plan; attendance and competency records; feedback; effectiveness evaluation; CPD records.', N'Training is planned, documented, evaluated and continuously improved.', N'NABH 6th Edition, HRM, HRM-PT-004'),
  (N'HRM-PT-005', N'Role-Based Clinical and Operational Competency', N'Ensure staff receive training appropriate to job descriptions, including specialist clinical, patient-handling, communication, CPR and infection-prevention competencies.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Departments; Nursing; Blood Bank; HR; IPC; Training
Suggested owner: Department Heads / Training Head
Trigger / frequency: At appointment; role assignment; periodic refresher; before undertaking relevant tasks

Procedure / key activities:
Map roles to required competencies; train blood transfusion staff in blood/product handling; train in vulnerable patient handling, control/restraint, healthcare communication, periodic CPR for direct-care staff and IPC; assess competency.

Evidence expectations:
Job descriptions; competency matrix; training records; CPR records; blood transfusion training; vulnerable patient and restraint training; IPC records.', N'Staff demonstrate training and competence aligned with assigned duties.', N'NABH 6th Edition, HRM, HRM-PT-005'),
  (N'HRM-PT-006', N'Staff Safety, Risk and Emergency Preparedness Training', N'Train staff in organisational safety, risk identification and control, incident procedures, occupational safety, disaster management, fire/non-fire emergencies and quality improvement.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Safety; Quality; Risk; Fire & Safety; Occupational Health; HR
Suggested owner: Safety Officer / Quality Head
Trigger / frequency: At induction; periodic refresher; after plan/procedure change

Procedure / key activities:
Deliver training in safety programme; risk detection/handling/minimisation/elimination; incident response procedures; occupational safety; disaster plan; fire and non-fire emergency response; quality improvement.

Evidence expectations:
Training matrix; safety training records; incident procedure acknowledgements; emergency training/drill records; occupational safety records; quality training.', N'Staff know how to prevent risks and respond to incidents and emergencies.', N'NABH 6th Edition, HRM, HRM-PT-006'),
  (N'HRM-PT-007', N'Staff Performance Appraisal and Development', N'Operate a defined appraisal system with induction awareness, predetermined criteria, defined intervals, documentation and development outcomes.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: HR; Department Heads; Line Managers
Suggested owner: HR Head
Trigger / frequency: At induction; defined appraisal cycle; role change

Procedure / key activities:
Communicate appraisal system; define criteria; conduct appraisals at approved intervals; document results; use outcomes for development and performance improvement.

Evidence expectations:
Appraisal policy; criteria; induction records; completed appraisal forms; development plans; review records.', N'Performance is evaluated consistently and appraisal informs staff development.', N'NABH 6th Edition, HRM, HRM-PT-007'),
  (N'HRM-PT-008', N'Disciplinary and Grievance Management', N'Maintain lawful, fair and communicated disciplinary and grievance processes, including appeal provisions and grievance redressal.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: HR; Legal; Ethics; Department Heads
Suggested owner: HR Head / Grievance Officer
Trigger / frequency: On policy review; on grievance/disciplinary case

Procedure / key activities:
Document procedures; communicate mechanisms to all staff categories; apply natural justice; align with prevailing law; provide appeals in disciplinary cases; investigate and redress grievances.

Evidence expectations:
Disciplinary and grievance policy; communication records; case files; appeal records; grievance register; resolution and closure evidence.', N'Disciplinary and grievance matters are handled transparently, fairly and lawfully.', N'NABH 6th Edition, HRM, HRM-PT-008'),
  (N'HRM-PT-009', N'Staff Occupational Health, Safety and Workplace Violence Prevention', N'Address staff health and occupational hazards, conduct annual health checks for direct-care staff, treat workplace injuries and prevent/manage workplace violence.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Occupational Health; HR; Safety; Security; Clinical Departments
Suggested owner: Occupational Health Head / HR Head
Trigger / frequency: At least annual health checks for direct-care staff; on injury or violence event; ongoing hazard control

Procedure / key activities:
Implement staff health policy; identify occupational hazards; conduct and document annual health checks for direct-care staff; provide treatment after workplace injury; maintain violence prevention and response measures.

Evidence expectations:
Occupational health policy; hazard assessments; annual health-check records; injury treatment records; violence prevention procedures; incident and follow-up records.', N'Staff health and safety risks are addressed and workplace injuries/violence are managed.', N'NABH 6th Edition, HRM, HRM-PT-009'),
  (N'HRM-PT-010', N'Staff Personal Records and Confidentiality', N'Maintain confidential personal files for all staff containing qualifications, job descriptions, credential verification, health status, training, education, evaluations and remarks.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: HR Operations; Records; IT/Privacy
Suggested owner: HR Head
Trigger / frequency: At onboarding; on qualification/role/training change; ongoing access control

Procedure / key activities:
Create personal file for each staff member; restrict access; maintain required personal and employment information; update credentials and health status; retain in-service training, education and evaluation records.

Evidence expectations:
Personnel files; access controls; credential records; health records; training records; evaluation and remarks; retention/access logs.', N'Complete and confidential staff records are maintained and kept current.', N'NABH 6th Edition, HRM, HRM-PT-010'),
  (N'HRM-PT-011', N'Medical Professional Credentialing and Privileging', N'Identify medical professionals authorised to provide unsupervised care, verify and update credentials, define privileges and ensure practice remains within granted privileges.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Medical Administration; HR; Medical Council/Registration Verification; Clinical Departments
Suggested owner: Medical Director / Credentialing Committee
Trigger / frequency: Before granting privileges; periodic renewal/update; on scope change

Procedure / key activities:
Identify professionals permitted to practise independently; document and periodically update education, registration, training and experience; verify information where possible; grant privileges aligned to credentials; communicate services and scope; monitor practice against privileges.

Evidence expectations:
Credential files; registration verification; qualifications and experience; privilege forms; scope-of-practice register; communication records; monitoring/audit evidence.', N'Medical professionals provide care only within verified and granted privileges.', N'NABH 6th Edition, HRM, HRM-PT-011'),
  (N'HRM-PT-012', N'Nursing Professional Credentialing and Privileging', N'Identify nursing staff authorised to provide unsupervised care, verify and update credentials, define privileges and ensure nursing practice remains within granted privileges.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Nursing Administration; HR; Nursing Education; Clinical Departments
Suggested owner: Nursing Superintendent / Credentialing Committee
Trigger / frequency: Before granting privileges; periodic renewal/update; on scope change

Procedure / key activities:
Identify nurses permitted to practise independently; document and periodically update education, registration, training and experience; verify information where possible; grant privileges aligned to credentials; communicate services and scope; monitor practice against privileges.

Evidence expectations:
Nursing credential files; registration verification; qualifications and experience; privilege forms; scope-of-practice register; communication records; monitoring/audit evidence.', N'Nursing professionals provide care only within verified and granted privileges.', N'NABH 6th Edition, HRM, HRM-PT-012'),
  (N'HRM-PT-013', N'Para-Clinical Professional Credentialing and Privileging', N'Identify para-clinical professionals authorised to provide unsupervised patient care, verify and update credentials, define privileges and ensure practice remains within granted privileges.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Para-clinical Departments; HR; Clinical Administration
Suggested owner: Department Head / Credentialing Committee
Trigger / frequency: Before granting privileges; periodic renewal/update; on scope change

Procedure / key activities:
Identify para-clinical professionals permitted to practise independently; verify, document and periodically update education, registration, training and experience; grant privileges aligned to credentials; communicate services and scope; monitor practice against privileges.

Evidence expectations:
Credential files; registration verification; qualification and experience records; privilege forms; scope-of-practice register; communication and monitoring evidence.', N'Para-clinical professionals provide care only within verified and granted privileges.', N'NABH 6th Edition, HRM, HRM-PT-013'),
  (N'IMS-PT-001', N'Information Needs and Digital Health Technology Governance', N'Identify stakeholder information needs and govern the capture, dissemination, acquisition, maintenance, contingency, quality, external contribution and appropriate use of digital health technology.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Information Management; IT; Clinical Governance; Administration
Suggested owner: Management Representative / Information Management Lead
Trigger / frequency: As specified by the applicable process; periodic review and when information systems, record practices or requirements change.

Procedure / key activities:
1) Define the process owner and approved procedure. 2) Establish roles, workflow and controls. 3) Operate the process and retain evidence. 4) Monitor exceptions and deficiencies. 5) Review effectiveness and update the process when required.

Evidence expectations:
Approved policies/procedures; registers and logs; system records and reports; access/approval records; review minutes; audit results; corrective action records, as applicable.', N'The hospital operates a controlled, traceable and reviewable information-management practice addressing the mapped NABH requirements.', N'NABH 6th Edition, IMS, IMS-PT-001'),
  (N'IMS-PT-002', N'Data and Information Lifecycle Management', N'Standardise data collection, analysis, dissemination, storage and retrieval, with clinical and managerial participation.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Information Management; MIS; HIS; Clinical Operations
Suggested owner: Information Management Lead / MIS Head
Trigger / frequency: As specified by the applicable process; periodic review and when information systems, record practices or requirements change.

Procedure / key activities:
1) Define the process owner and approved procedure. 2) Establish roles, workflow and controls. 3) Operate the process and retain evidence. 4) Monitor exceptions and deficiencies. 5) Review effectiveness and update the process when required.

Evidence expectations:
Approved policies/procedures; registers and logs; system records and reports; access/approval records; review minutes; audit results; corrective action records, as applicable.', N'The hospital operates a controlled, traceable and reviewable information-management practice addressing the mapped NABH requirements.', N'NABH 6th Edition, IMS, IMS-PT-002'),
  (N'IMS-PT-003', N'Medical Record Creation and Documentation Control', N'Create uniquely identified, complete, current and chronological medical records with defined contents, authorised authors, authenticated entries and controlled abbreviations.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Medical Records; Health Information Management; Clinical Services
Suggested owner: Medical Records Officer / Health Information Manager
Trigger / frequency: As specified by the applicable process; periodic review and when information systems, record practices or requirements change.

Procedure / key activities:
1) Define the process owner and approved procedure. 2) Establish roles, workflow and controls. 3) Operate the process and retain evidence. 4) Monitor exceptions and deficiencies. 5) Review effectiveness and update the process when required.

Evidence expectations:
Approved policies/procedures; registers and logs; system records and reports; access/approval records; review minutes; audit results; corrective action records, as applicable.', N'The hospital operates a controlled, traceable and reviewable information-management practice addressing the mapped NABH requirements.', N'NABH 6th Edition, IMS, IMS-PT-003'),
  (N'IMS-PT-004', N'Medical Record Continuity of Care', N'Ensure medical records contain the information needed to evidence admission, assessment, investigation, treatment, procedures, transfer, discharge and death-related documentation, and are accessible to care providers.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Services; Medical Records; Health Information Management
Suggested owner: Medical Records Officer / Clinical Services Head
Trigger / frequency: As specified by the applicable process; periodic review and when information systems, record practices or requirements change.

Procedure / key activities:
1) Define the process owner and approved procedure. 2) Establish roles, workflow and controls. 3) Operate the process and retain evidence. 4) Monitor exceptions and deficiencies. 5) Review effectiveness and update the process when required.

Evidence expectations:
Approved policies/procedures; registers and logs; system records and reports; access/approval records; review minutes; audit results; corrective action records, as applicable.', N'The hospital operates a controlled, traceable and reviewable information-management practice addressing the mapped NABH requirements.', N'NABH 6th Edition, IMS, IMS-PT-004'),
  (N'IMS-PT-005', N'Confidentiality, Integrity and Security of Information', N'Protect the confidentiality, integrity and security of records, data and information; govern technology improvements, disclosures and access requests.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Information Security; IT; Legal; Medical Records
Suggested owner: Information Security Officer / IT Head
Trigger / frequency: As specified by the applicable process; periodic review and when information systems, record practices or requirements change.

Procedure / key activities:
1) Define the process owner and approved procedure. 2) Establish roles, workflow and controls. 3) Operate the process and retain evidence. 4) Monitor exceptions and deficiencies. 5) Review effectiveness and update the process when required.

Evidence expectations:
Approved policies/procedures; registers and logs; system records and reports; access/approval records; review minutes; audit results; corrective action records, as applicable.', N'The hospital operates a controlled, traceable and reviewable information-management practice addressing the mapped NABH requirements.', N'NABH 6th Edition, IMS, IMS-PT-005'),
  (N'IMS-PT-006', N'Document Control, Retention and Secure Destruction', N'Control current documents and information, retain clinical records according to requirements, protect retained records and destroy records in accordance with written guidance.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Quality; Document Control; Medical Records; IT
Suggested owner: Quality Manager / Medical Records Officer
Trigger / frequency: As specified by the applicable process; periodic review and when information systems, record practices or requirements change.

Procedure / key activities:
1) Define the process owner and approved procedure. 2) Establish roles, workflow and controls. 3) Operate the process and retain evidence. 4) Monitor exceptions and deficiencies. 5) Review effectiveness and update the process when required.

Evidence expectations:
Approved policies/procedures; registers and logs; system records and reports; access/approval records; review minutes; audit results; corrective action records, as applicable.', N'The hospital operates a controlled, traceable and reviewable information-management practice addressing the mapped NABH requirements.', N'NABH 6th Edition, IMS, IMS-PT-006'),
  (N'IMS-PT-007', N'Medical Record Audit and Improvement', N'Conduct periodic, statistically representative medical record reviews using identified reviewers and parameters; document deficiencies and implement corrective and preventive measures.

Practice type: Regulatory-driven
Industry: Hospitals
Business functions: Clinical Audit; Quality; Medical Records
Suggested owner: Quality Manager / Medical Records Audit Lead
Trigger / frequency: As specified by the applicable process; periodic review and when information systems, record practices or requirements change.

Procedure / key activities:
1) Define the process owner and approved procedure. 2) Establish roles, workflow and controls. 3) Operate the process and retain evidence. 4) Monitor exceptions and deficiencies. 5) Review effectiveness and update the process when required.

Evidence expectations:
Approved policies/procedures; registers and logs; system records and reports; access/approval records; review minutes; audit results; corrective action records, as applicable.', N'The hospital operates a controlled, traceable and reviewable information-management practice addressing the mapped NABH requirements.', N'NABH 6th Edition, IMS, IMS-PT-007');
INSERT #obl(code, type_code, name, obl_text, keywords, remarks, attribute, operator, state_value, unit, tolerance, action, trigger_condition, prohibited, scope) VALUES
  (N'AAC1-A', N'Execution', N'Define the healthcare services offered by the organisation.', N'The source requires services to be defined and aligned with community needs.', N'NABH 6th Edition, AAC1-A', N'NABH obligation id: AAC1-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: defining the service catalogue is an implementation activity, not a continuing measurable state.', NULL, NULL, NULL, NULL, NULL, N'Define the healthcare services offered by the organisation.', N'Service portfolio definition', NULL, NULL),
  (N'AAC1-B1', N'Execution', N'Provide diagnostic services necessary for each defined clinical service.', N'A distinct service capability expectation within the compound source statement.', N'NABH 6th Edition, AAC1-B1', N'NABH obligation id: AAC1-B1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: providing diagnostic services is an action/implementation requirement.', NULL, NULL, NULL, NULL, NULL, N'Provide diagnostic services necessary for each defined clinical service.', N'Per defined clinical service', NULL, NULL),
  (N'AAC1-B2', N'Execution', N'Provide treatment services necessary for each defined clinical service.', N'A distinct service capability expectation within the compound source statement.', N'NABH 6th Edition, AAC1-B2', N'NABH obligation id: AAC1-B2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: providing treatment services is an action/implementation requirement.', NULL, NULL, NULL, NULL, NULL, N'Provide treatment services necessary for each defined clinical service.', N'Per defined clinical service', NULL, NULL),
  (N'AAC1-B3', N'Execution', N'Assign suitably qualified personnel to each defined clinical service.', N'Personnel qualification is a separate capability expectation.', N'NABH 6th Edition, AAC1-B3', N'NABH obligation id: AAC1-B3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: assigning qualified personnel is an implementation activity.', NULL, NULL, NULL, NULL, NULL, N'Assign suitably qualified personnel to each defined clinical service.', N'Per defined clinical service', NULL, NULL),
  (N'AAC1-B4', N'Execution', N'Ensure each defined clinical service has appropriate outpatient, inpatient, daycare and emergency coverage.', N'Preserves the four care settings named in the source.', N'NABH 6th Edition, AAC1-B4', N'NABH obligation id: AAC1-B4
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: arranging outpatient, inpatient, daycare and emergency cover is an operational activity.', NULL, NULL, NULL, NULL, NULL, N'Ensure each defined clinical service has appropriate outpatient, inpatient, daycare and emergency coverage.', N'Across applicable care settings', NULL, NULL),
  (N'AAC1-C', N'Execution', N'Define the scope of clinical services for every department.', N'The scope must be defined at departmental level.', N'NABH 6th Edition, AAC1-C', N'NABH obligation id: AAC1-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: defining departmental service scope is an implementation activity.', NULL, NULL, NULL, NULL, NULL, N'Define the scope of clinical services for every department.', N'Department/service establishment or change', NULL, NULL),
  (N'AAC1-D', N'Execution', N'Display the organisation’s defined clinical services prominently.', N'A visible operational action is required.', N'NABH 6th Edition, AAC1-D', N'NABH obligation id: AAC1-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Display the organisation’s defined clinical services prominently.', N'On publication or change of service portfolio', NULL, NULL),
  (N'AAC2-A', N'State', N'Maintain written guidance governing patient registration and admission.', N'Written guidance is explicitly required.', N'NABH 6th Edition, AAC2-A', N'NABH obligation id: AAC2-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Proposed State attribute/value is an operational representation and requires hospital SME validation; no numeric threshold inferred from source.', N'patient_registration_admission.guidance', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'AAC2-B', N'Execution', N'Generate a unique identification number when patient registration is completed.', N'The timing is explicit in the source.', N'NABH 6th Edition, AAC2-B', N'NABH obligation id: AAC2-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Generate a unique identification number when patient registration is completed.', N'At completion of each registration', NULL, NULL),
  (N'AAC2-C', N'Constraint', N'Accept a patient only when the organisation can provide the required service.', N'This is an acceptance boundary, not merely a workflow step.', N'NABH 6th Edition, AAC2-C', N'NABH obligation id: AAC2-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Accept a patient only when the organisation can provide the required service.', N'At each acceptance/admission decision'),
  (N'AAC2-D', N'Execution', N'Include procedures for managing patients when beds are unavailable in the written guidance.', N'The source expressly requires this contingency in written guidance.', N'NABH 6th Edition, AAC2-D', N'NABH obligation id: AAC2-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: incorporating bed-unavailability procedures into guidance is an action.', NULL, NULL, NULL, NULL, NULL, N'Include procedures for managing patients when beds are unavailable in the written guidance.', N'When admission capacity is constrained', NULL, NULL),
  (N'AAC2-E', N'Execution', N'Prioritise access to healthcare services according to each patient’s clinical needs.', N'Clinical need is the governing prioritisation criterion.', N'NABH 6th Edition, AAC2-E', N'NABH obligation id: AAC2-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Prioritise access to healthcare services according to each patient’s clinical needs.', N'At access/queue prioritisation', NULL, NULL),
  (N'AAC3-A', N'Execution', N'Apply an appropriate process when patients are transferred into the organisation.', N'Operational process for incoming transfers.', N'NABH 6th Edition, AAC3-A', N'NABH obligation id: AAC3-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Apply an appropriate process when patients are transferred into the organisation.', N'On every transfer-in', NULL, NULL),
  (N'AAC3-B', N'Execution', N'Apply an appropriate process when patients are transferred out or referred to another facility.', N'Operational process for outgoing transfers and referrals.', N'NABH 6th Edition, AAC3-B', N'NABH obligation id: AAC3-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Apply an appropriate process when patients are transferred out or referred to another facility.', N'On every transfer-out/referral', NULL, NULL),
  (N'AAC3-C', N'Execution', N'Select accompanying personnel whose capability is appropriate to the patient’s clinical condition during transfer or referral.', N'Staffing must match the patient’s clinical condition.', N'NABH 6th Edition, AAC3-C', N'NABH obligation id: AAC3-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Select accompanying personnel whose capability is appropriate to the patient’s clinical condition during transfer or referral.', N'Before and during each transfer/referral', NULL, NULL),
  (N'AAC3-D', N'Execution', N'Provide a summary of the patient’s condition and treatment given when transferring or referring the patient.', N'The summary is a required transfer information output.', N'NABH 6th Edition, AAC3-D', N'NABH obligation id: AAC3-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide a summary of the patient’s condition and treatment given when transferring or referring the patient.', N'At transfer/referral handoff', NULL, NULL),
  (N'AAC4-A', N'Execution', N'Use a standardised initial-assessment approach for outpatient, daycare, inpatient and emergency patients.', N'All four patient settings are retained.', N'NABH 6th Edition, AAC4-A', N'NABH obligation id: AAC4-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use a standardised initial-assessment approach for outpatient, daycare, inpatient and emergency patients.', N'At initial assessment', NULL, NULL),
  (N'AAC4-B', N'Constraint', N'Ensure initial assessments are performed by qualified personnel.', N'Qualification is a condition on who may perform the assessment.', N'NABH 6th Edition, AAC4-B', N'NABH obligation id: AAC4-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure initial assessments are performed by qualified personnel.', N'At assignment and performance of each initial assessment'),
  (N'AAC4-C', N'Constraint', N'Complete the initial assessment within a timeframe determined by the patient’s needs.', N'The source does not specify a universal numeric timeframe.', N'NABH 6th Edition, AAC4-C', N'NABH obligation id: AAC4-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Complete the initial assessment within a timeframe determined by the patient’s needs.', N'At initial assessment; urgency based on patient need'),
  (N'AAC4-D1', N'Execution', N'Include a nursing assessment in the initial assessment of daycare patients.', N'One setting-specific component of the compound source statement.', N'NABH 6th Edition, AAC4-D1', N'NABH obligation id: AAC4-D1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include a nursing assessment in the initial assessment of daycare patients.', N'At daycare admission', NULL, NULL),
  (N'AAC4-D2', N'Execution', N'Include a nursing assessment in the initial assessment of inpatients.', N'One setting-specific component of the compound source statement.', N'NABH 6th Edition, AAC4-D2', N'NABH obligation id: AAC4-D2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include a nursing assessment in the initial assessment of inpatients.', N'At inpatient admission', NULL, NULL),
  (N'AAC4-D3', N'Constraint', N'Perform the nursing assessment at the time of admission.', N'Explicit timing requirement.', N'NABH 6th Edition, AAC4-D3', N'NABH obligation id: AAC4-D3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Perform the nursing assessment at the time of admission.', N'At admission'),
  (N'AAC4-D4', N'Execution', N'Document the nursing assessment.', N'Explicit documentation requirement.', N'NABH 6th Edition, AAC4-D4', N'NABH obligation id: AAC4-D4
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document the nursing assessment.', N'At completion of nursing assessment', NULL, NULL),
  (N'AAC4-E', N'Execution', N'Create a documented care plan as an outcome of the initial inpatient assessment.', N'The care plan is both an assessment output and a documented record.', N'NABH 6th Edition, AAC4-E', N'NABH obligation id: AAC4-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Create a documented care plan as an outcome of the initial inpatient assessment.', N'Following initial inpatient assessment', NULL, NULL),
  (N'AAC4-F', N'Constraint', N'Obtain the countersignature of the clinician in charge on the care plan within 24 hours.', N'The numeric qualifier is verified and restored from the PDF.', N'NABH 6th Edition, AAC4-F', N'NABH obligation id: AAC4-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Obtain the countersignature of the clinician in charge on the care plan within 24 hours.', N'Within 24 hours'),
  (N'AAC4-G', N'Execution', N'Identify special post-discharge care needs in the care plan.', N'The source requires identification of post-discharge needs.', N'NABH 6th Edition, AAC4-G', N'NABH obligation id: AAC4-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify special post-discharge care needs in the care plan.', N'During care-plan preparation/review', NULL, NULL),
  (N'AAC5-A1', N'Execution', N'Reassess patients at intervals appropriate to their clinical condition.', N'The source does not prescribe a fixed interval.', N'NABH 6th Edition, AAC5-A1', N'NABH obligation id: AAC5-A1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Reassess patients at intervals appropriate to their clinical condition.', N'At clinically appropriate intervals', NULL, NULL),
  (N'AAC5-A2', N'Execution', N'Use reassessment to determine the patient’s response to treatment.', N'Distinct purpose of reassessment.', N'NABH 6th Edition, AAC5-A2', N'NABH obligation id: AAC5-A2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use reassessment to determine the patient’s response to treatment.', N'At each reassessment', NULL, NULL),
  (N'AAC5-A3', N'Execution', N'Use reassessment findings to plan further treatment or discharge.', N'Distinct decision output.', N'NABH 6th Edition, AAC5-A3', N'NABH obligation id: AAC5-A3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use reassessment findings to plan further treatment or discharge.', N'Following reassessment', NULL, NULL),
  (N'AAC5-B', N'Execution', N'Inform outpatients of their next follow-up when appropriate.', N'Follow-up communication is conditional on appropriateness.', N'NABH 6th Edition, AAC5-B', N'NABH obligation id: AAC5-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Inform outpatients of their next follow-up when appropriate.', N'At the end of the outpatient encounter', NULL, NULL),
  (N'AAC5-C1', N'Execution', N'Monitor the inpatient care plan during reassessment.', N'Monitoring is distinct from modification.', N'NABH 6th Edition, AAC5-C1', N'NABH obligation id: AAC5-C1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor the inpatient care plan during reassessment.', N'At inpatient reassessment', NULL, NULL),
  (N'AAC5-C2', N'Execution', N'Modify the inpatient care plan when reassessment identifies a need for change.', N'A change is triggered by reassessment findings.', N'NABH 6th Edition, AAC5-C2', N'NABH obligation id: AAC5-C2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified Event Response to Execution: trigger is a clinical reassessment finding, not a People or Asset event.', NULL, NULL, NULL, NULL, NULL, N'Modify the inpatient care plan when reassessment identifies a need for change.', N'When reassessment identifies that modification is necessary', NULL, NULL),
  (N'AAC5-D', N'Execution', N'Document reassessments performed by staff involved in direct clinical care.', N'Documentation responsibility applies to direct-care staff.', N'NABH 6th Edition, AAC5-D', N'NABH obligation id: AAC5-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document reassessments performed by staff involved in direct clinical care.', N'At each reassessment', NULL, NULL),
  (N'AAC5-E1', N'Execution', N'Establish guidelines for identifying early warning signs of clinical change or deterioration.', N'The source requires guidelines and implementation.', N'NABH 6th Edition, AAC5-E1', N'NABH obligation id: AAC5-E1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified State to Execution: establishing guidelines and processes is an implementation activity.', NULL, NULL, NULL, NULL, NULL, N'Establish guidelines for identifying early warning signs of clinical change or deterioration.', N'Before implementation of the deterioration-recognition process', NULL, NULL),
  (N'AAC5-E2', N'Execution', N'Implement processes to identify early warning signs of clinical change or deterioration.', N'Operational implementation is separately required.', N'NABH 6th Edition, AAC5-E2', N'NABH obligation id: AAC5-E2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement processes to identify early warning signs of clinical change or deterioration.', N'During ongoing patient monitoring', NULL, NULL),
  (N'AAC5-E3', N'Execution', N'Initiate prompt intervention when early warning signs indicate clinical change or deterioration.', N'The source explicitly links recognition to prompt intervention.', N'NABH 6th Edition, AAC5-E3', N'NABH obligation id: AAC5-E3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation. Reclassified Event Response to Execution: trigger is identification of clinical warning signs/deterioration, not a People or Asset event.', NULL, NULL, NULL, NULL, NULL, N'Initiate prompt intervention when early warning signs indicate clinical change or deterioration.', N'When warning signs are identified', NULL, NULL),
  (N'AAC6-A', N'Execution', N'Define laboratory service scope proportionate to the healthcare services provided.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-A', N'NABH obligation id: AAC6-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: defining laboratory scope is an implementation activity.', NULL, NULL, NULL, NULL, NULL, N'Define laboratory service scope proportionate to the healthcare services provided.', N'Service portfolio design/review', NULL, NULL),
  (N'AAC6-B', N'State', N'Maintain physical infrastructure and equipment adequate for the defined laboratory scope.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-B', N'NABH obligation id: AAC6-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Proposed State attribute/value is an operational representation and requires hospital SME validation; no numeric threshold inferred from source.', N'laboratory.infrastructure_adequate', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'AAC6-C', N'State', N'Maintain human resources adequate for the defined laboratory scope.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-C', N'NABH obligation id: AAC6-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Proposed State attribute/value is an operational representation and requires hospital SME validation; no numeric threshold inferred from source.', N'laboratory.staffing_adequate', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'AAC6-D-1', N'Constraint', N'Ensure investigations are performed by qualified and trained personnel.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-D-1', N'NABH obligation id: AAC6-D-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure investigations are performed by qualified and trained personnel.', N'Each investigation'),
  (N'AAC6-D-2', N'Constraint', N'Ensure investigations are supervised by qualified and trained personnel.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-D-2', N'NABH obligation id: AAC6-D-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure investigations are supervised by qualified and trained personnel.', N'During service delivery'),
  (N'AAC6-D-3', N'Constraint', N'Ensure results are reported by qualified and trained personnel.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-D-3', N'NABH obligation id: AAC6-D-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure results are reported by qualified and trained personnel.', N'At result reporting'),
  (N'AAC6-E-1', N'Execution', N'Process test requisitions according to written guidance.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-E-1', N'NABH obligation id: AAC6-E-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Process test requisitions according to written guidance.', N'Each test requisition', NULL, NULL),
  (N'AAC6-E-2', N'Execution', N'Perform specimen collection, identification, handling and safe transportation according to written guidance.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-E-2', N'NABH obligation id: AAC6-E-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform specimen collection, identification, handling and safe transportation according to written guidance.', N'Each specimen', NULL, NULL),
  (N'AAC6-E-3', N'Execution', N'Perform specimen processing and disposal according to written guidance.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-E-3', N'NABH obligation id: AAC6-E-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform specimen processing and disposal according to written guidance.', N'Each specimen', NULL, NULL),
  (N'AAC6-F', N'Constraint', N'Make laboratory results available within a defined timeframe.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-F', N'NABH obligation id: AAC6-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Make laboratory results available within a defined timeframe.', N'Each test category'),
  (N'AAC6-G', N'Execution', N'Communicate critical laboratory results to the concerned person at the earliest.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-G', N'NABH obligation id: AAC6-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified Event Response to Execution: trigger is identification of a critical laboratory result, not a People or Asset event.', NULL, NULL, NULL, NULL, NULL, N'Communicate critical laboratory results to the concerned person at the earliest.', N'When a critical result is identified', NULL, NULL),
  (N'AAC6-H', N'Execution', N'Report laboratory results in a standardised manner.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-H', N'NABH obligation id: AAC6-H
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Report laboratory results in a standardised manner.', N'At result validation/release', NULL, NULL),
  (N'AAC6-I', N'Execution', N'Maintain a mechanism to recall or amend laboratory reports whenever applicable.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-I', N'NABH obligation id: AAC6-I
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified Event Response to Execution: report recall/amendment is a clinical/laboratory workflow condition, not a People or Asset event.', NULL, NULL, NULL, NULL, NULL, N'Maintain a mechanism to recall or amend laboratory reports whenever applicable.', N'When recall/amendment is warranted', NULL, NULL),
  (N'AAC6-J', N'Constraint', N'Outsource unavailable laboratory tests to organisations selected on the basis of their quality assurance system.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC6-J', N'NABH obligation id: AAC6-J
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Outsource unavailable laboratory tests to organisations selected on the basis of their quality assurance system.', N'When test unavailable internally'),
  (N'AAC7-A', N'Execution', N'Implement the laboratory quality assurance programme.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC7-A', N'NABH obligation id: AAC7-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement the laboratory quality assurance programme.', N'Ongoing programme cycle', NULL, NULL),
  (N'AAC7-B', N'Execution', N'Use internal quality control to assure the quality of test results.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC7-B', N'NABH obligation id: AAC7-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use internal quality control to assure the quality of test results.', N'As defined in laboratory QC programme', NULL, NULL),
  (N'AAC7-C', N'Execution', N'Participate in proficiency testing or an external quality assurance scheme.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC7-C', N'NABH obligation id: AAC7-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Participate in proficiency testing or an external quality assurance scheme.', N'According to scheme schedule', NULL, NULL),
  (N'AAC7-D', N'Execution', N'Include clinico-pathological meetings in the laboratory quality assurance programme.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC7-D', N'NABH obligation id: AAC7-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: including meetings in the QA programme is a programme-design/implementation action.', NULL, NULL, NULL, NULL, NULL, N'Include clinico-pathological meetings in the laboratory quality assurance programme.', N'Programme design/schedule', NULL, NULL),
  (N'AAC7-E', N'Execution', N'Implement the laboratory safety programme.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC7-E', N'NABH obligation id: AAC7-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement the laboratory safety programme.', N'Ongoing programme cycle', NULL, NULL),
  (N'AAC7-F', N'Execution', N'Train laboratory personnel appropriately in safe practices.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC7-F', N'NABH obligation id: AAC7-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Train laboratory personnel appropriately in safe practices.', N'Induction and periodic training', NULL, NULL),
  (N'AAC7-G', N'Execution', N'Provide laboratory personnel with appropriate safety measures.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC7-G', N'NABH obligation id: AAC7-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: providing safety measures is an action requirement.', NULL, NULL, NULL, NULL, NULL, N'Provide laboratory personnel with appropriate safety measures.', N'Before and during laboratory work', NULL, NULL),
  (N'AAC8-A', N'Constraint', N'Ensure imaging services comply with legal and other requirements.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-A', N'NABH obligation id: AAC8-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure imaging services comply with legal and other requirements.', N'Before operation and on regulatory change'),
  (N'AAC8-B', N'Execution', N'Define imaging service scope proportionate to the healthcare services provided.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-B', N'NABH obligation id: AAC8-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: defining imaging scope is an implementation activity.', NULL, NULL, NULL, NULL, NULL, N'Define imaging service scope proportionate to the healthcare services provided.', N'Service portfolio design/review', NULL, NULL),
  (N'AAC8-C-1', N'State', N'Maintain physical infrastructure and equipment adequate for the defined imaging scope.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-C-1', N'NABH obligation id: AAC8-C-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Proposed State attribute/value is an operational representation and requires hospital SME validation; no numeric threshold inferred from source.', N'imaging.infrastructure_adequate', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'AAC8-C-2', N'State', N'Maintain human resources adequate for the defined imaging scope.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-C-2', N'NABH obligation id: AAC8-C-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Proposed State attribute/value is an operational representation and requires hospital SME validation; no numeric threshold inferred from source.', N'imaging.staffing_adequate', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'AAC8-D-1', N'Constraint', N'Ensure imaging investigations are performed by qualified and trained personnel.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-D-1', N'NABH obligation id: AAC8-D-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure imaging investigations are performed by qualified and trained personnel.', N'Each investigation'),
  (N'AAC8-D-2', N'Constraint', N'Ensure imaging investigations are supervised by qualified and trained personnel.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-D-2', N'NABH obligation id: AAC8-D-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure imaging investigations are supervised by qualified and trained personnel.', N'During service delivery'),
  (N'AAC8-D-3', N'Constraint', N'Ensure imaging investigations are interpreted by qualified and trained personnel.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-D-3', N'NABH obligation id: AAC8-D-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure imaging investigations are interpreted by qualified and trained personnel.', N'At interpretation'),
  (N'AAC8-E', N'Constraint', N'Make imaging results available within a defined timeframe.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-E', N'NABH obligation id: AAC8-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Make imaging results available within a defined timeframe.', N'Each imaging service category'),
  (N'AAC8-F', N'Execution', N'Immediately communicate critical imaging results to the concerned personnel.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-F', N'NABH obligation id: AAC8-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified Event Response to Execution: trigger is identification of a critical imaging result, not a People or Asset event.', NULL, NULL, NULL, NULL, NULL, N'Immediately communicate critical imaging results to the concerned personnel.', N'When a critical result is identified', NULL, NULL),
  (N'AAC8-G', N'Execution', N'Report imaging results in a standardised manner.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-G', N'NABH obligation id: AAC8-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Report imaging results in a standardised manner.', N'At result validation/release', NULL, NULL),
  (N'AAC8-H', N'Execution', N'Maintain a mechanism to recall or amend imaging reports whenever applicable.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-H', N'NABH obligation id: AAC8-H
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified Event Response to Execution: report recall/amendment is a clinical/imaging workflow condition, not a People or Asset event.', NULL, NULL, NULL, NULL, NULL, N'Maintain a mechanism to recall or amend imaging reports whenever applicable.', N'When recall/amendment is warranted', NULL, NULL),
  (N'AAC8-I', N'Constraint', N'Outsource unavailable imaging tests to organisations selected on the basis of their quality assurance system.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC8-I', N'NABH obligation id: AAC8-I
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Outsource unavailable imaging tests to organisations selected on the basis of their quality assurance system.', N'When test unavailable internally'),
  (N'AAC9-A', N'Execution', N'Implement the quality assurance programme for imaging services.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-A', N'NABH obligation id: AAC9-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement the quality assurance programme for imaging services.', N'Ongoing programme cycle', NULL, NULL),
  (N'AAC9-B', N'Constraint', N'Ensure imaging investigations and procedures are appropriate to the clinical indication.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-B', N'NABH obligation id: AAC9-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure imaging investigations and procedures are appropriate to the clinical indication.', N'At request validation/protocol selection'),
  (N'AAC9-C', N'Execution', N'Conduct periodic internal or external peer review of imaging results using appropriate sampling.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-C', N'NABH obligation id: AAC9-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Conduct periodic internal or external peer review of imaging results using appropriate sampling.', N'At defined periodic intervals', NULL, NULL),
  (N'AAC9-D', N'Execution', N'Include clinico-radiological meetings in the imaging quality assurance programme.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-D', N'NABH obligation id: AAC9-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: including meetings in the QA programme is a programme-design/implementation action.', NULL, NULL, NULL, NULL, NULL, N'Include clinico-radiological meetings in the imaging quality assurance programme.', N'Programme design/schedule', NULL, NULL),
  (N'AAC9-E', N'Execution', N'Document corrective and preventive actions arising from the imaging quality assurance programme.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-E', N'NABH obligation id: AAC9-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document corrective and preventive actions arising from the imaging quality assurance programme.', N'When action is identified', NULL, NULL),
  (N'AAC9-F', N'Execution', N'Implement the radiation-safety programme.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-F', N'NABH obligation id: AAC9-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement the radiation-safety programme.', N'Ongoing programme cycle', NULL, NULL),
  (N'AAC9-G', N'Execution', N'Screen patients for relevant safety risks before imaging.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-G', N'NABH obligation id: AAC9-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Screen patients for relevant safety risks before imaging.', N'Before each applicable procedure', NULL, NULL),
  (N'AAC9-H-1', N'Constraint', N'Ensure imaging personnel use appropriate radiation-safety and monitoring devices where applicable.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-H-1', N'NABH obligation id: AAC9-H-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure imaging personnel use appropriate radiation-safety and monitoring devices where applicable.', N'During applicable imaging work'),
  (N'AAC9-H-2', N'Constraint', N'Ensure patients use appropriate radiation-safety and monitoring devices where applicable.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-H-2', N'NABH obligation id: AAC9-H-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Ensure patients use appropriate radiation-safety and monitoring devices where applicable.', N'During applicable procedures'),
  (N'AAC9-I-1', N'Execution', N'Test radiation-safety and monitoring devices periodically.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-I-1', N'NABH obligation id: AAC9-I-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Test radiation-safety and monitoring devices periodically.', N'At defined intervals', NULL, NULL),
  (N'AAC9-I-2', N'Execution', N'Document the results of device tests.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-I-2', N'NABH obligation id: AAC9-I-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document the results of device tests.', N'After each test', NULL, NULL),
  (N'AAC9-J', N'Execution', N'Train imaging and ancillary personnel in imaging safety and radiation-safety measures.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-J', N'NABH obligation id: AAC9-J
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Train imaging and ancillary personnel in imaging safety and radiation-safety measures.', N'Induction and periodic training', NULL, NULL),
  (N'AAC9-K', N'Execution', N'Display imaging safety signage prominently in all appropriate locations.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC9-K', N'NABH obligation id: AAC9-K
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Display imaging safety signage prominently in all appropriate locations.', N'At relevant locations; review after changes', NULL, NULL),
  (N'AAC10-A', N'Execution', N'Identify a qualified individual responsible for the patient’s care during all phases of care.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-A', N'NABH obligation id: AAC10-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: identifying the responsible qualified individual is an assignment action.', NULL, NULL, NULL, NULL, NULL, N'Identify a qualified individual responsible for the patient’s care during all phases of care.', N'Throughout each care episode', NULL, NULL),
  (N'AAC10-B', N'Execution', N'Coordinate patient care in all care settings within the organisation.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-B', N'NABH obligation id: AAC10-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Coordinate patient care in all care settings within the organisation.', N'Throughout care episode and transitions', NULL, NULL),
  (N'AAC10-C', N'Execution', N'Share information about patient care and response to treatment among medical, nursing and other care providers.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-C', N'NABH obligation id: AAC10-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Share information about patient care and response to treatment among medical, nursing and other care providers.', N'At coordination points and relevant changes', NULL, NULL),
  (N'AAC10-D', N'Execution', N'Use standardised hand-over communication at each staffing shift, between shifts and during transfers between units/departments.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-D', N'NABH obligation id: AAC10-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use standardised hand-over communication at each staffing shift, between shifts and during transfers between units/departments.', N'Every shift handover and inter-unit transfer', NULL, NULL),
  (N'AAC10-E', N'Execution', N'Perform patient transfers within the organisation safely.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-E', N'NABH obligation id: AAC10-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform patient transfers within the organisation safely.', N'Every internal transfer', NULL, NULL),
  (N'AAC10-F', N'Execution', N'Govern referrals to other departments/specialities through written guidance.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-F', N'NABH obligation id: AAC10-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: ensuring referrals follow written guidance is an operational process requirement.', NULL, NULL, NULL, NULL, NULL, N'Govern referrals to other departments/specialities through written guidance.', N'Before referral operations', NULL, NULL),
  (N'AAC10-G-1', N'Constraint', N'Adhere to defined timelines for predictable service delivery.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-G-1', N'NABH obligation id: AAC10-G-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Adhere to defined timelines for predictable service delivery.', N'During scheduled service delivery'),
  (N'AAC10-G-2', N'Execution', N'Inform the patient/family/caregiver whenever the service schedule changes.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-G-2', N'NABH obligation id: AAC10-G-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified Event Response to Execution: trigger is a service schedule change, not a People or Asset event.', NULL, NULL, NULL, NULL, NULL, N'Inform the patient/family/caregiver whenever the service schedule changes.', N'Whenever a schedule changes', NULL, NULL),
  (N'AAC10-H', N'Execution', N'Monitor whether adequate clinical intervention has occurred in response to each critical value alert.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC10-H', N'NABH obligation id: AAC10-H
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor whether adequate clinical intervention has occurred in response to each critical value alert.', N'After each critical value alert until intervention confirmed', NULL, NULL),
  (N'AAC11-A', N'State', N'Maintain written guidance for preventive and promotive care implementation in line with the organisation’s scope.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC11-A', N'NABH obligation id: AAC11-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Proposed State attribute/value is an operational representation and requires hospital SME validation; no numeric threshold inferred from source.', N'preventive_promotive_care.guidance', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'AAC11-B', N'Execution', N'Define evidence-based, context-specific and age-appropriate screening for non-communicable diseases.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC11-B', N'NABH obligation id: AAC11-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: defining an evidence-based screening approach is an implementation activity.', NULL, NULL, NULL, NULL, NULL, N'Define evidence-based, context-specific and age-appropriate screening for non-communicable diseases.', N'Programme design/review', NULL, NULL),
  (N'AAC11-C-1', N'Execution', N'Advise mental health screening wherever applicable.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC11-C-1', N'NABH obligation id: AAC11-C-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Advise mental health screening wherever applicable.', N'Applicable patient encounters', NULL, NULL),
  (N'AAC11-C-2', N'Execution', N'Advise appropriate intervention wherever applicable following mental health screening.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC11-C-2', N'NABH obligation id: AAC11-C-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Advise appropriate intervention wherever applicable following mental health screening.', N'When screening indicates need', NULL, NULL),
  (N'AAC11-D', N'Execution', N'Advise evidence-based and context-specific paediatric and adult immunisation wherever applicable.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC11-D', N'NABH obligation id: AAC11-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Advise evidence-based and context-specific paediatric and adult immunisation wherever applicable.', N'Applicable patient encounters', NULL, NULL),
  (N'AAC11-E', N'Execution', N'Use a multidisciplinary approach to provide health education on lifestyle modifications.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC11-E', N'NABH obligation id: AAC11-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use a multidisciplinary approach to provide health education on lifestyle modifications.', N'Applicable health education activities', NULL, NULL),
  (N'AAC12-A', N'Execution', N'Plan discharge in consultation with the patient and/or family.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-A', N'NABH obligation id: AAC12-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Plan discharge in consultation with the patient and/or family.', N'During discharge planning', NULL, NULL),
  (N'AAC12-B', N'Execution', N'Coordinate discharge among involved departments and agencies, including medico-legal and absconded cases.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-B', N'NABH obligation id: AAC12-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Coordinate discharge among involved departments and agencies, including medico-legal and absconded cases.', N'Every discharge and special-case pathway', NULL, NULL),
  (N'AAC12-C', N'State', N'Maintain written guidance governing discharge of patients leaving against medical advice.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-C', N'NABH obligation id: AAC12-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Proposed State attribute/value is an operational representation and requires hospital SME validation; no numeric threshold inferred from source.', N'discharge_against_medical_advice.guidance', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'AAC12-D', N'Execution', N'Provide a discharge summary to every patient leaving the organisation, including patients leaving against medical advice.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-D', N'NABH obligation id: AAC12-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide a discharge summary to every patient leaving the organisation, including patients leaving against medical advice.', N'Every discharge', NULL, NULL),
  (N'AAC12-E', N'Execution', N'Adhere to the planned discharge.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-E', N'NABH obligation id: AAC12-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Adhere to the planned discharge.', N'At discharge', NULL, NULL),
  (N'AAC12-F', N'Execution', N'Provide care through domiciliary visits to expand access to health practices wherever applicable.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-F', N'NABH obligation id: AAC12-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide care through domiciliary visits to expand access to health practices wherever applicable.', N'When domiciliary care applies', NULL, NULL),
  (N'AAC12-G-1', N'Execution', N'Monitor patient discharge time.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-G-1', N'NABH obligation id: AAC12-G-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor patient discharge time.', N'Ongoing/per discharge', NULL, NULL),
  (N'AAC12-G-2', N'Execution', N'Set appropriate benchmarks for discharge time.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-G-2', N'NABH obligation id: AAC12-G-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: setting discharge-time benchmarks is an implementation action.', NULL, NULL, NULL, NULL, NULL, N'Set appropriate benchmarks for discharge time.', N'Performance planning/review', NULL, NULL),
  (N'AAC12-G-3', N'Execution', N'Continually improve discharge time performance.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC12-G-3', N'NABH obligation id: AAC12-G-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Continually improve discharge time performance.', N'Following monitoring and review', NULL, NULL),
  (N'AAC13-A', N'Constraint', N'Provide the discharge summary to the patient at the time of discharge.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC13-A', N'NABH obligation id: AAC13-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Provide the discharge summary to the patient at the time of discharge.', N'At every discharge'),
  (N'AAC13-B', N'Execution', N'Use standardised content in the discharge summary.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC13-B', N'NABH obligation id: AAC13-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation. Reclassified State to Execution: using standardised discharge-summary content is an operational action.', NULL, NULL, NULL, NULL, NULL, N'Use standardised content in the discharge summary.', N'Template design and each discharge', NULL, NULL),
  (N'AAC13-C-1', N'Execution', N'Include follow-up advice in the discharge summary in an understandable manner.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC13-C-1', N'NABH obligation id: AAC13-C-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include follow-up advice in the discharge summary in an understandable manner.', N'At summary preparation', NULL, NULL),
  (N'AAC13-C-2', N'Execution', N'Include medication instructions in an understandable manner.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC13-C-2', N'NABH obligation id: AAC13-C-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include medication instructions in an understandable manner.', N'At summary preparation', NULL, NULL),
  (N'AAC13-C-3', N'Execution', N'Include other instructions in an understandable manner.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC13-C-3', N'NABH obligation id: AAC13-C-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include other instructions in an understandable manner.', N'At summary preparation', NULL, NULL),
  (N'AAC13-D', N'Execution', N'Include instructions explaining when and how to obtain urgent care in the discharge summary.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC13-D', N'NABH obligation id: AAC13-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include instructions explaining when and how to obtain urgent care in the discharge summary.', N'At summary preparation', NULL, NULL),
  (N'AAC13-E', N'Constraint', N'Include the cause of death in the case summary when the patient has died.', N'Semantic decomposition of the complete NABH source element; not a verbatim source quote.', N'NABH 6th Edition, AAC13-E', N'NABH obligation id: AAC13-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Include the cause of death in the case summary when the patient has died.', N'When preparing a death case summary'),
  (N'COP1-A', N'Execution', N'Provide uniform care to patients in accordance with written guidance.', N'Implementation of uniform care under written guidance.', N'NABH 6th Edition, COP1-A', N'NABH obligation id: COP1-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide uniform care to patients in accordance with written guidance.', N'Across all applicable patient-care settings', NULL, NULL),
  (N'COP1-B', N'Execution', N'Use a uniform patient-identification process that uses at least two identifiers.', N'The two-identifier minimum is explicit.', N'NABH 6th Edition, COP1-B', N'NABH obligation id: COP1-B
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Use a uniform patient-identification process that uses at least two identifiers.', N'Operational identification process requirement; not a prohibition.', NULL, NULL),
  (N'COP1-C', N'Execution', N'Implement evidence-based clinical practice guidelines and/or clinical protocols to guide uniform patient care.', N'Implementation obligation.', N'NABH 6th Edition, COP1-C', N'NABH obligation id: COP1-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement evidence-based clinical practice guidelines and/or clinical protocols to guide uniform patient care.', N'During clinical care and guideline/protocol review', NULL, NULL),
  (N'COP1-D-1', N'Execution', N'Develop clinical care pathways.', N'Development requirement.', N'NABH 6th Edition, COP1-D-1', N'NABH obligation id: COP1-D-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Develop clinical care pathways.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP1-D-2', N'Execution', N'Follow clinical care pathways consistently across all settings of care.', N'Consistency across settings.', N'NABH 6th Edition, COP1-D-2', N'NABH obligation id: COP1-D-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Follow clinical care pathways consistently across all settings of care.', N'Across each applicable care setting', NULL, NULL),
  (N'COP1-D-3', N'Execution', N'Review clinical care pathways periodically.', N'Periodic review.', N'NABH 6th Edition, COP1-D-3', N'NABH obligation id: COP1-D-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Review clinical care pathways periodically.', N'At defined periodic intervals', NULL, NULL),
  (N'COP1-E-1', N'Execution', N'Plan multidisciplinary and multispeciality care, where appropriate, based on best clinical practices and/or clinical practice guidelines.', N'Planning obligation.', N'NABH 6th Edition, COP1-E-1', N'NABH obligation id: COP1-E-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Plan multidisciplinary and multispeciality care, where appropriate, based on best clinical practices and/or clinical practice guidelines.', N'When multidisciplinary/multispeciality care is appropriate', NULL, NULL),
  (N'COP1-E-2', N'Execution', N'Deliver planned multidisciplinary and multispeciality care uniformly across the organisation, where appropriate.', N'Uniform delivery obligation.', N'NABH 6th Edition, COP1-E-2', N'NABH obligation id: COP1-E-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Deliver planned multidisciplinary and multispeciality care uniformly across the organisation, where appropriate.', N'During delivery of applicable care', NULL, NULL),
  (N'COP1-F', N'Execution', N'Provide telemedicine safely and securely in accordance with written guidance.', N'Safety, security and written-guidance conditions.', N'NABH 6th Edition, COP1-F', N'NABH obligation id: COP1-F
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Provide telemedicine safely and securely in accordance with written guidance.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP2-A', N'State', N'Maintain an easily accessible identified area with adequate and appropriate resources to receive and manage emergency patients.', N'Area, accessibility and resource expectations.', N'NABH 6th Edition, COP2-A', N'NABH obligation id: COP2-A
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'emergency_department.emergency_receiving_area', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP2-B-1', N'Execution', N'Plan measures to prevent patient overcrowding in the emergency department.', N'Planning requirement.', N'NABH 6th Edition, COP2-B-1', N'NABH obligation id: COP2-B-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Plan measures to prevent patient overcrowding in the emergency department.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP2-B-2', N'Execution', N'Implement emergency crowd-management measures.', N'Implementation requirement.', N'NABH 6th Edition, COP2-B-2', N'NABH obligation id: COP2-B-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement emergency crowd-management measures.', N'When crowding risk/conditions arise and during routine operations', NULL, NULL),
  (N'COP2-C', N'Constraint', N'Provide emergency care in accordance with statutory requirements, including medico-legal case requirements, and written guidance.', N'Legal and procedural conditions.', N'NABH 6th Edition, COP2-C', N'NABH obligation id: COP2-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Provide emergency care in accordance with statutory requirements, including medico-legal case requirements, and written guidance.', N'Every emergency episode, including medico-legal cases'),
  (N'COP2-D', N'Execution', N'Use a triage system to guide initiation of appropriate emergency care.', N'Triage guides care initiation.', N'NABH 6th Edition, COP2-D', N'NABH obligation id: COP2-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use a triage system to guide initiation of appropriate emergency care.', N'At emergency presentation and prioritisation', NULL, NULL),
  (N'COP2-E', N'Execution', N'Reassess patients waiting in emergency when their status changes, as appropriate.', N'Change-triggered reassessment.', N'NABH 6th Edition, COP2-E', N'NABH obligation id: COP2-E
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Reassess patients waiting in emergency when their status changes, as appropriate.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP2-F-1', N'Execution', N'Document patient admission from emergency.', N'One of the three documented disposition outcomes.', N'NABH 6th Edition, COP2-F-1', N'NABH obligation id: COP2-F-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document patient admission from emergency.', N'At admission', NULL, NULL),
  (N'COP2-F-2', N'Execution', N'Document discharge of the patient to home from emergency.', N'Disposition documentation.', N'NABH 6th Edition, COP2-F-2', N'NABH obligation id: COP2-F-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document discharge of the patient to home from emergency.', N'At discharge home', NULL, NULL),
  (N'COP2-F-3', N'Execution', N'Document transfer of the patient to another organisation.', N'Disposition documentation.', N'NABH 6th Edition, COP2-F-3', N'NABH obligation id: COP2-F-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document transfer of the patient to another organisation.', N'At inter-organisation transfer', NULL, NULL),
  (N'COP2-G', N'Execution', N'Provide the patient with a discharge or transfer note when discharged home or transferred to another organisation.', N'Required patient-facing note.', N'NABH 6th Edition, COP2-G', N'NABH obligation id: COP2-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide the patient with a discharge or transfer note when discharged home or transferred to another organisation.', N'At discharge home or external transfer', NULL, NULL),
  (N'COP2-H', N'Execution', N'Implement an emergency department quality assurance programme.', N'Implementation requirement.', N'NABH 6th Edition, COP2-H', N'NABH obligation id: COP2-H
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement an emergency department quality assurance programme.', N'Ongoing programme cycle', NULL, NULL),
  (N'COP2-I-1', N'State', N'Maintain a system to manage patients found dead on arrival.', N'Specific presentation pathway.', N'NABH 6th Edition, COP2-I-1', N'NABH obligation id: COP2-I-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'emergency_department.dead_on_arrival_management_system', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP2-I-2', N'State', N'Maintain a system to manage patients who die within a few minutes of arrival.', N'Separate presentation pathway.', N'NABH 6th Edition, COP2-I-2', N'NABH obligation id: COP2-I-2
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'emergency_department.early_death_management_system', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP3-A', N'State', N'Ensure access to ambulance services commensurate with the organisation’s service scope.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-A', N'NABH obligation id: COP3-A
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'ambulance.service_access_commensurate', N'=', N'commensurate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP3-B', N'State', N'Provide adequate access and space for ambulances.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-B', N'NABH obligation id: COP3-B
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'ambulance.access_and_space_adequacy', N'=', N'adequate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP3-C', N'State', N'Maintain ambulances fit for purpose and appropriately equipped.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-C', N'NABH obligation id: COP3-C
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'ambulance.vehicle_fitness', N'=', N'fit_for_purpose', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP3-D', N'State', N'Ensure ambulances are operated by trained personnel.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-D', N'NABH obligation id: COP3-D
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'ambulance.operator_training_status', N'=', N'trained', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP3-E-1', N'Execution', N'Check ambulance functioning status daily.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-E-1', N'NABH obligation id: COP3-E-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Check ambulance functioning status daily.', N'Daily', NULL, NULL),
  (N'COP3-E-2', N'Execution', N'Check ambulance medical equipment daily.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-E-2', N'NABH obligation id: COP3-E-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Check ambulance medical equipment daily.', N'Daily', NULL, NULL),
  (N'COP3-E-3', N'Execution', N'Check ambulance emergency medications and consumables daily.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-E-3', N'NABH obligation id: COP3-E-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Check ambulance emergency medications and consumables daily.', N'Daily', NULL, NULL),
  (N'COP3-F', N'State', N'Provide ambulances with a proper communication system.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-F', N'NABH obligation id: COP3-F
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'ambulance.communication_system', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP3-G', N'Execution', N'Identify opportunities for the emergency department to initiate treatment at the earliest while the patient is in transit to the organisation.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP3-G', N'NABH obligation id: COP3-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify opportunities for the emergency department to initiate treatment at the earliest while the patient is in transit to the organisation.', N'During ambulance transit, where clinically feasible', NULL, NULL),
  (N'COP4-A', N'Execution', N'Identify potential community emergencies, epidemics and other disasters.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP4-A', N'NABH obligation id: COP4-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify potential community emergencies, epidemics and other disasters.', N'Risk assessment and periodic review', NULL, NULL),
  (N'COP4-B', N'Execution', N'Manage community emergencies, epidemics and other disasters in accordance with a documented plan.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP4-B', N'NABH obligation id: COP4-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Manage community emergencies, epidemics and other disasters in accordance with a documented plan.', N'When such an emergency/disaster occurs', NULL, NULL),
  (N'COP4-C', N'State', N'Make medical supplies, equipment and materials available for such emergencies.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP4-C', N'NABH obligation id: COP4-C
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'disaster_response.emergency_supplies_and_equipment', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP4-D', N'Execution', N'Test the documented plan at least twice a year.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP4-D', N'NABH obligation id: COP4-D
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Test the documented plan at least twice a year.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP5-A', N'State', N'Ensure cardio-pulmonary resuscitation services are available at all times.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-A', N'NABH obligation id: COP5-A
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'resuscitation.service_availability', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP5-A-2', N'Execution', N'Provide cardio-pulmonary resuscitation services to patients whenever required.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-A-2', N'NABH obligation id: COP5-A-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide cardio-pulmonary resuscitation services to patients whenever required.', N'Whenever CPR is clinically required', NULL, NULL),
  (N'COP5-B', N'Execution', N'Comply with assigned roles and responsibilities during cardio-pulmonary resuscitation.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-B', N'NABH obligation id: COP5-B
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Comply with assigned roles and responsibilities during cardio-pulmonary resuscitation.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP5-C', N'State', N'Make medical equipment for cardio-pulmonary resuscitation available in various areas of the organisation.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-C', N'NABH obligation id: COP5-C
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'resuscitation.equipment_availability', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP5-C-2', N'State', N'Make medications for cardio-pulmonary resuscitation available in various areas of the organisation.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-C-2', N'NABH obligation id: COP5-C-2
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'resuscitation.medication_availability', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP5-D', N'Execution', N'Record events occurring during cardio-pulmonary resuscitation.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-D', N'NABH obligation id: COP5-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Record events occurring during cardio-pulmonary resuscitation.', N'During/after each CPR event', NULL, NULL),
  (N'COP5-E', N'Execution', N'Have a multidisciplinary committee analyse cardio-pulmonary resuscitation events after the event.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-E', N'NABH obligation id: COP5-E
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Have a multidisciplinary committee analyse cardio-pulmonary resuscitation events after the event.', N'After each event / defined review cycle', NULL, NULL),
  (N'COP5-F', N'Execution', N'Take corrective and preventive measures based on post-event analysis.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP5-F', N'NABH obligation id: COP5-F
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Take corrective and preventive measures based on post-event analysis.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP6-A', N'Execution', N'Provide nursing care in accordance with written guidance.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-A', N'NABH obligation id: COP6-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide nursing care in accordance with written guidance.', N'Throughout nursing care', NULL, NULL),
  (N'COP6-B', N'Execution', N'Assign patient care in accordance with good clinical/nursing practice.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-B', N'NABH obligation id: COP6-B
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Assign patient care in accordance with good clinical/nursing practice.', N'At each patient-care assignment', NULL, NULL),
  (N'COP6-C', N'Execution', N'Implement acuity-based staffing to improve patient outcomes.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-C', N'NABH obligation id: COP6-C
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement acuity-based staffing to improve patient outcomes.', N'At roster planning and acuity changes', NULL, NULL),
  (N'COP6-D-1', N'Execution', N'Align nursing care with overall patient care.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-D-1', N'NABH obligation id: COP6-D-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Align nursing care with overall patient care.', N'Throughout the care episode', NULL, NULL),
  (N'COP6-D-2', N'Execution', N'Integrate nursing care with overall patient care and document the integration.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-D-2', N'NABH obligation id: COP6-D-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Integrate nursing care with overall patient care and document the integration.', N'During care planning/review and documentation', NULL, NULL),
  (N'COP6-E-1', N'State', N'Provide nurses with appropriate equipment for safe and efficient nursing care.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-E-1', N'NABH obligation id: COP6-E-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'nursing.equipment_appropriateness', N'=', N'appropriate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP6-E-2', N'State', N'Provide nurses with adequate equipment for safe and efficient nursing care.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-E-2', N'NABH obligation id: COP6-E-2
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'nursing.equipment_adequacy', N'=', N'adequate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP6-F', N'State', N'Empower nurses to make patient-care decisions within their scope of practice.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP6-F', N'NABH obligation id: COP6-F
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'nursing.decision_authority_within_scope', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP7-A', N'Execution', N'Perform clinical procedures based on the clinical needs of the patient.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-A', N'NABH obligation id: COP7-A
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Perform clinical procedures based on the clinical needs of the patient.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP7-B-1', N'Execution', N'Perform clinical procedures in accordance with written guidance.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-B-1', N'NABH obligation id: COP7-B-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Perform clinical procedures in accordance with written guidance.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP7-B-2', N'Execution', N'Perform clinical procedures safely.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-B-2', N'NABH obligation id: COP7-B-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform clinical procedures safely.', N'During each procedure', NULL, NULL),
  (N'COP7-C-1', N'Execution', N'Ensure qualified personnel order clinical procedures.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-C-1', N'NABH obligation id: COP7-C-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Ensure qualified personnel order clinical procedures.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP7-C-2', N'Execution', N'Ensure qualified personnel plan clinical procedures.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-C-2', N'NABH obligation id: COP7-C-2
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Ensure qualified personnel plan clinical procedures.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP7-C-3', N'Execution', N'Ensure qualified personnel perform procedures.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-C-3', N'NABH obligation id: COP7-C-3
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Ensure qualified personnel perform procedures.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP7-C-4', N'Execution', N'Ensure qualified personnel assist in performing procedures.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-C-4', N'NABH obligation id: COP7-C-4
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Ensure qualified personnel assist in performing procedures.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP7-D-1', N'Constraint', N'Apply safeguards to prevent wrong-patient events during clinical procedures.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-D-1', N'NABH obligation id: COP7-D-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Apply safeguards to prevent wrong-patient events during clinical procedures.', N'Before and during each procedure'),
  (N'COP7-D-2', N'Constraint', N'Apply safeguards to prevent wrong-procedure events.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-D-2', N'NABH obligation id: COP7-D-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Apply safeguards to prevent wrong-procedure events.', N'Before and during each procedure'),
  (N'COP7-D-3', N'Constraint', N'Apply safeguards to prevent wrong-site events.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-D-3', N'NABH obligation id: COP7-D-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Apply safeguards to prevent wrong-site events.', N'Before and during each procedure'),
  (N'COP7-E', N'Execution', N'Obtain informed consent from the personnel performing the procedure, where applicable.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-E', N'NABH obligation id: COP7-E
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Obtain informed consent from the personnel performing the procedure, where applicable.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP7-F-1', N'Execution', N'Monitor patients appropriately during clinical procedures.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-F-1', N'NABH obligation id: COP7-F-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor patients appropriately during clinical procedures.', N'During each procedure', NULL, NULL),
  (N'COP7-F-2', N'Execution', N'Monitor patients appropriately after clinical procedures.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-F-2', N'NABH obligation id: COP7-F-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor patients appropriately after clinical procedures.', N'After each procedure', NULL, NULL),
  (N'COP7-G', N'Execution', N'Document clinical procedures accurately in the patient record.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP7-G', N'NABH obligation id: COP7-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document clinical procedures accurately in the patient record.', N'At completion of each procedure', NULL, NULL),
  (N'COP8-A', N'State', N'Define transfusion service scope commensurate with the organisation’s services.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-A', N'NABH obligation id: COP8-A
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'transfusion.service_scope_alignment', N'=', N'commensurate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP8-B-1', N'Execution', N'Establish written-guidance-based processes for blood/component collection.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-B-1', N'NABH obligation id: COP8-B-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Establish written-guidance-based processes for blood/component collection.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP8-B-2', N'Execution', N'Implement written-guidance-based processes for blood/component collection, testing, storage and distribution.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-B-2', N'NABH obligation id: COP8-B-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement written-guidance-based processes for blood/component collection, testing, storage and distribution.', N'Each applicable process/transaction', NULL, NULL),
  (N'COP8-C', N'Execution', N'Store blood and components safely from collection until transfusion.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-C', N'NABH obligation id: COP8-C
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Store blood and components safely from collection until transfusion.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP8-D-1', N'Execution', N'Ensure safe use of blood and blood components.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-D-1', N'NABH obligation id: COP8-D-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Ensure safe use of blood and blood components.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP8-D-2', N'Execution', N'Ensure rational use of blood and blood components.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-D-2', N'NABH obligation id: COP8-D-2
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Ensure rational use of blood and blood components.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP8-E-1', N'State', N'Make blood/blood components available for emergency use within a defined timeframe.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-E-1', N'NABH obligation id: COP8-E-1
Review status: Revised draft – hospital SME review required
Reviewer notes: State expresses availability only. NABH source requires a defined timeframe but does not state a numeric value here; configure timeframe from approved hospital policy, not by inventing a threshold.', N'transfusion.emergency_blood_availability', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP8-E-2', N'State', N'Make blood/blood components available for routine use within a defined timeframe.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-E-2', N'NABH obligation id: COP8-E-2
Review status: Revised draft – hospital SME review required
Reviewer notes: State expresses availability only. NABH source requires a defined timeframe but does not state a numeric value here; configure timeframe from approved hospital policy, not by inventing a threshold.', N'transfusion.routine_blood_availability', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP8-F-1', N'Execution', N'Collect the post-transfusion form.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-F-1', N'NABH obligation id: COP8-F-1
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Collect the post-transfusion form.', N'After each transfusion', NULL, NULL),
  (N'COP8-F-2', N'Execution', N'Identify any transfusion reactions.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-F-2', N'NABH obligation id: COP8-F-2
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Identify any transfusion reactions.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP8-F-3', N'Execution', N'Analyse identified transfusion reactions for preventive and corrective actions.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-F-3', N'NABH obligation id: COP8-F-3
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Analyse identified transfusion reactions for preventive and corrective actions.', N'Following reaction identification', NULL, NULL),
  (N'COP8-G', N'Execution', N'Implement a transfusion services quality assurance programme.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP8-G', N'NABH obligation id: COP8-G
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement a transfusion services quality assurance programme.', N'Ongoing programme cycle', NULL, NULL),
  (N'COP9-A', N'Execution', N'Provide ICU and HDU patient care in accordance with written guidance.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-A', N'NABH obligation id: COP9-A
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide ICU and HDU patient care in accordance with written guidance.', N'Throughout ICU/HDU care', NULL, NULL),
  (N'COP9-B-1', N'State', N'Define admission criteria for ICU and HDU.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-B-1', N'NABH obligation id: COP9-B-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'icu.admission_criteria', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP9-B-2', N'Execution', N'Implement defined ICU and HDU admission criteria.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-B-2', N'NABH obligation id: COP9-B-2
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement defined ICU and HDU admission criteria.', N'At each admission', NULL, NULL),
  (N'COP9-B-3', N'State', N'Define discharge criteria for ICU and HDU.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-B-3', N'NABH obligation id: COP9-B-3
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'icu.discharge_criteria', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP9-B-4', N'Execution', N'Implement defined ICU and HDU discharge criteria.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-B-4', N'NABH obligation id: COP9-B-4
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement defined ICU and HDU discharge criteria.', N'At each discharge', NULL, NULL),
  (N'COP9-C-1', N'State', N'Make adequate staff available for ICU/HDU care.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-C-1', N'NABH obligation id: COP9-C-1
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'icu.staffing_adequacy', N'=', N'adequate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP9-C-2', N'State', N'Make adequate equipment available for ICU/HDU care.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-C-2', N'NABH obligation id: COP9-C-2
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'icu.equipment_adequacy', N'=', N'adequate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP9-D', N'Execution', N'Follow defined procedures when ICU/HDU beds are in shortage.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-D', N'NABH obligation id: COP9-D
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Follow defined procedures when ICU/HDU beds are in shortage.', N'When bed shortages occur', NULL, NULL),
  (N'COP9-E', N'Execution', N'Follow infection prevention and control practices in ICU/HDU.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-E', N'NABH obligation id: COP9-E
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', NULL, NULL, NULL, NULL, NULL, N'Follow infection prevention and control practices in ICU/HDU.', N'Reclassified: this is an activity/procedure to perform, not a continuously true condition or a prohibition. Review required.', NULL, NULL),
  (N'COP9-F', N'Execution', N'Implement an ICU/HDU quality assurance programme.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-F', N'NABH obligation id: COP9-F
Review status: Draft – human review required
Reviewer notes: Derived from complete source element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement an ICU/HDU quality assurance programme.', N'Ongoing programme cycle', NULL, NULL),
  (N'COP9-G', N'State', N'Maintain a mechanism to counsel the patient and/or family periodically.', N'Derived from the complete source objective element.', N'NABH 6th Edition, COP9-G', N'NABH obligation id: COP9-G
Review status: Revised draft – hospital SME review required
Reviewer notes: COP batch 1 QA: reclassified using user''s GRAC rules; State syntax proposed for operational configuration and requires hospital SME validation.', N'icu.patient_family_counselling_mechanism', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP10-A-B2', N'Execution', N'Provide obstetric services safely and in an organised manner.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-A-B2', N'NABH obligation id: COP10-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide obstetric services safely and in an organised manner.', N'Organise and provide obstetric services safely.', NULL, NULL),
  (N'COP10-B-B2', N'Execution', N'Identify high-risk obstetric cases, provide appropriate care, and refer cases to an appropriate centre when needed.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-B-B2', N'NABH obligation id: COP10-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify high-risk obstetric cases, provide appropriate care, and refer cases to an appropriate centre when needed.', N'Identification, care and referral when indicated.', NULL, NULL),
  (N'COP10-C-B2', N'State', N'Personnel caring for high-risk obstetric cases are competent.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP10-C-B2', N'NABH obligation id: COP10-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'clinical_team.high_risk_obstetric_competence', N'=', N'competent', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP10-D-B2', N'Execution', N'Provide antenatal services.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-D-B2', N'NABH obligation id: COP10-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide antenatal services.', N'Antenatal service delivery.', NULL, NULL),
  (N'COP10-E-B2', N'Execution', N'Encourage and welcome a birth companion during labour.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-E-B2', N'NABH obligation id: COP10-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Encourage and welcome a birth companion during labour.', N'Birth companion support during labour.', NULL, NULL),
  (N'COP10-F-B2', N'Execution', N'Treat pregnant women and their companions cordially and respectfully, and protect the pregnant woman''s privacy and confidentiality during her stay.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-F-B2', N'NABH obligation id: COP10-F-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Treat pregnant women and their companions cordially and respectfully, and protect the pregnant woman''s privacy and confidentiality during her stay.', N'Respectful care and privacy safeguards.', NULL, NULL),
  (N'COP10-G-B2', N'Execution', N'Have the treating doctor explain danger signs and important care activities to the pregnant woman and her companion.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-G-B2', N'NABH obligation id: COP10-G-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Have the treating doctor explain danger signs and important care activities to the pregnant woman and her companion.', N'Counselling and explanation by treating doctor.', NULL, NULL),
  (N'COP10-H-B2', N'Execution', N'Include maternal nutrition in obstetric patient assessment.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-H-B2', N'NABH obligation id: COP10-H-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include maternal nutrition in obstetric patient assessment.', N'Maternal nutrition assessment.', NULL, NULL),
  (N'COP10-I-B2', N'Execution', N'Perform appropriate perinatal and postnatal monitoring.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-I-B2', N'NABH obligation id: COP10-I-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform appropriate perinatal and postnatal monitoring.', N'Perinatal and postnatal monitoring.', NULL, NULL),
  (N'COP10-J-B2', N'State', N'Facilities for care of neonates of high-risk obstetric cases are available.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP10-J-B2', N'NABH obligation id: COP10-J-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'neonatal_care.facility_capability', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP10-K-B2', N'Constraint', N'Adhere to legal and defined Assisted Reproductive Technology practices.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP10-K-B2', N'NABH obligation id: COP10-K-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Adhere to legal and defined Assisted Reproductive Technology practices.', N'Do not conduct ART practices outside legal and defined requirements.'),
  (N'COP11-A-B2', N'Execution', N'Organise and provide paediatric services safely.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP11-A-B2', N'NABH obligation id: COP11-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Organise and provide paediatric services safely.', N'Paediatric service delivery.', NULL, NULL),
  (N'COP11-B-B2', N'Execution', N'Provide neonatal care in accordance with national or international guidelines.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP11-B-B2', N'NABH obligation id: COP11-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide neonatal care in accordance with national or international guidelines.', N'Guideline-concordant neonatal care.', NULL, NULL),
  (N'COP11-C-B2', N'State', N'Personnel caring for children have age-specific competency.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP11-C-B2', N'NABH obligation id: COP11-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'clinical_team.paediatric_age_specific_competence', N'=', N'competent', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP11-D-B2', N'Execution', N'Make provisions for special care of children.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP11-D-B2', N'NABH obligation id: COP11-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Make provisions for special care of children.', N'Special care arrangements.', NULL, NULL),
  (N'COP11-E-B2', N'Execution', N'Include growth, developmental, immunisation and nutritional assessment in paediatric assessment.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP11-E-B2', N'NABH obligation id: COP11-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include growth, developmental, immunisation and nutritional assessment in paediatric assessment.', N'Four specified assessment components.', NULL, NULL),
  (N'COP11-F-B2', N'Execution', N'Implement measures to prevent child or neonate abduction and abuse.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP11-F-B2', N'NABH obligation id: COP11-F-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement measures to prevent child or neonate abduction and abuse.', N'Prevention measures for abduction and abuse.', NULL, NULL),
  (N'COP11-G-B2', N'Execution', N'Educate the child''s family about nutrition, immunisation and safe parenting.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP11-G-B2', N'NABH obligation id: COP11-G-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Educate the child''s family about nutrition, immunisation and safe parenting.', N'Family education.', NULL, NULL),
  (N'COP11-H-B2', N'Execution', N'Provide adolescent-friendly healthcare services.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP11-H-B2', N'NABH obligation id: COP11-H-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide adolescent-friendly healthcare services.', N'Adolescent-friendly service delivery.', NULL, NULL),
  (N'COP12-A-B2', N'Execution', N'Administer procedural sedation in a consistent manner.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP12-A-B2', N'NABH obligation id: COP12-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Administer procedural sedation in a consistent manner.', N'Consistent procedural sedation administration.', NULL, NULL),
  (N'COP12-B-B2', N'Execution', N'Obtain informed consent before administering procedural sedation.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP12-B-B2', N'NABH obligation id: COP12-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Obtain informed consent before administering procedural sedation.', N'Consent before sedation.', NULL, NULL),
  (N'COP12-C-B2', N'State', N'Persons administering procedural sedation are competent.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP12-C-B2', N'NABH obligation id: COP12-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'clinical_team.sedation_administrator_competence', N'=', N'competent', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP12-D-B2', N'State', N'The person monitoring sedation is different from the person performing the procedure.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP12-D-B2', N'NABH obligation id: COP12-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'sedation.monitoring_person_id', N'!=', N'procedure.performing_person_id', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP12-E-B2', N'Execution', N'Monitor heart rate, cardiac rhythm, respiratory rate, blood pressure, oxygen saturation and level of sedation during the procedure.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP12-E-B2', N'NABH obligation id: COP12-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor heart rate, cardiac rhythm, respiratory rate, blood pressure, oxygen saturation and level of sedation during the procedure.', N'Minimum intra-procedure monitoring parameters.', NULL, NULL),
  (N'COP12-F-B2', N'Execution', N'Monitor patients after procedural sedation and document the monitoring.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP12-F-B2', N'NABH obligation id: COP12-F-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor patients after procedural sedation and document the monitoring.', N'Post-sedation monitoring and documentation.', NULL, NULL),
  (N'COP12-G-B2', N'Execution', N'Apply criteria to determine whether discharge from the observation or recovery area is appropriate.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP12-G-B2', N'NABH obligation id: COP12-G-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Apply criteria to determine whether discharge from the observation or recovery area is appropriate.', N'Discharge decision using criteria.', NULL, NULL),
  (N'COP12-H-B2', N'State', N'Equipment for managing patients who enter a deeper-than-intended level of sedation is available.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP12-H-B2', N'NABH obligation id: COP12-H-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'sedation.rescue_equipment_available', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP13-A-B2', N'Execution', N'Provide anaesthesia services in a consistent manner.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-A-B2', N'NABH obligation id: COP13-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide anaesthesia services in a consistent manner.', N'Consistent anaesthesia service delivery.', NULL, NULL),
  (N'COP13-B-B2', N'Execution', N'Perform pre-anaesthesia assessment, formulate an anaesthesia plan and document the plan.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-B-B2', N'NABH obligation id: COP13-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform pre-anaesthesia assessment, formulate an anaesthesia plan and document the plan.', N'Pre-anaesthesia assessment and documented plan.', NULL, NULL),
  (N'COP13-C-B2', N'Execution', N'Perform and document a pre-induction assessment.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-C-B2', N'NABH obligation id: COP13-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform and document a pre-induction assessment.', N'Pre-induction assessment.', NULL, NULL),
  (N'COP13-D-B2', N'Execution', N'Obtain informed consent for anaesthesia through the anaesthesiologist.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-D-B2', N'NABH obligation id: COP13-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Obtain informed consent for anaesthesia through the anaesthesiologist.', N'Consent by anaesthesiologist.', NULL, NULL),
  (N'COP13-E-B2', N'Execution', N'Regularly record temperature, heart rate, cardiac rhythm, respiratory rate, blood pressure, oxygen saturation and end-tidal carbon dioxide during anaesthesia.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-E-B2', N'NABH obligation id: COP13-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Regularly record temperature, heart rate, cardiac rhythm, respiratory rate, blood pressure, oxygen saturation and end-tidal carbon dioxide during anaesthesia.', N'Specified intra-anaesthesia monitoring and recording.', NULL, NULL),
  (N'COP13-F-B2', N'Execution', N'Monitor and document the patient''s post-anaesthesia status.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-F-B2', N'NABH obligation id: COP13-F-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Monitor and document the patient''s post-anaesthesia status.', N'Post-anaesthesia monitoring.', NULL, NULL),
  (N'COP13-G-B2', N'Execution', N'Apply defined criteria when transferring the patient from the recovery area.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-G-B2', N'NABH obligation id: COP13-G-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Apply defined criteria when transferring the patient from the recovery area.', N'Recovery transfer decision.', NULL, NULL),
  (N'COP13-H-B2', N'Execution', N'Document the type of anaesthesia and anaesthetic medications used in the patient record.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-H-B2', N'NABH obligation id: COP13-H-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document the type of anaesthesia and anaesthetic medications used in the patient record.', N'Anaesthesia and medication documentation.', NULL, NULL),
  (N'COP13-I-B2', N'Execution', N'Ensure procedures comply with infection prevention and control guidelines to prevent cross-infection between patients.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP13-I-B2', N'NABH obligation id: COP13-I-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure procedures comply with infection prevention and control guidelines to prevent cross-infection between patients.', N'Perform procedures in accordance with IPC guidelines.', NULL, NULL),
  (N'COP13-J-B2', N'Execution', N'Record and monitor intra-operative adverse anaesthesia events.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP13-J-B2', N'NABH obligation id: COP13-J-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Record and monitor intra-operative adverse anaesthesia events.', N'Adverse event recording and monitoring.', NULL, NULL),
  (N'COP14-A-B2', N'Execution', N'Provide surgical services in a consistent and safe manner.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP14-A-B2', N'NABH obligation id: COP14-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide surgical services in a consistent and safe manner.', N'Consistent and safe surgical service delivery.', NULL, NULL),
  (N'COP14-B-B2', N'Execution', N'Complete pre-operative assessment, document the pre-operative diagnosis and provide pre-operative instructions before surgery.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP14-B-B2', N'NABH obligation id: COP14-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Complete pre-operative assessment, document the pre-operative diagnosis and provide pre-operative instructions before surgery.', N'Pre-operative assessment, diagnosis and instructions.', NULL, NULL),
  (N'COP14-C-B2', N'Execution', N'Obtain informed consent from the surgeon before the procedure.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP14-C-B2', N'NABH obligation id: COP14-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Obtain informed consent from the surgeon before the procedure.', N'Surgeon obtains consent.', NULL, NULL),
  (N'COP14-D-B2', N'Constraint', N'Do not proceed with wrong-site, wrong-patient or wrong-surgery procedures.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP14-D-B2', N'NABH obligation id: COP14-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Do not proceed with wrong-site, wrong-patient or wrong-surgery procedures.', N'Prohibited patient/site/procedure mismatch.'),
  (N'COP14-E-B2', N'Execution', N'Document the operative note before transferring the patient out of recovery.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP14-E-B2', N'NABH obligation id: COP14-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document the operative note before transferring the patient out of recovery.', N'Operative note before transfer out of recovery.', NULL, NULL),
  (N'COP14-F-B2', N'Execution', N'Guide post-operative care through a documented plan.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP14-F-B2', N'NABH obligation id: COP14-F-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Guide post-operative care through a documented plan.', N'Documented post-operative care plan.', NULL, NULL),
  (N'COP14-G-B2', N'Execution', N'Ensure patient, personnel and material flows conform to infection prevention and control practices.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP14-G-B2', N'NABH obligation id: COP14-G-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure patient, personnel and material flows conform to infection prevention and control practices.', N'Implement and follow IPC-compliant flows.', NULL, NULL),
  (N'COP14-H-B2', N'State', N'Appropriate operating-theatre facilities are available.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP14-H-B2', N'NABH obligation id: COP14-H-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'operating_theatre.facilities_status', N'=', N'appropriate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP14-I-B2', N'Execution', N'Implement a quality assurance programme for surgical services.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP14-I-B2', N'NABH obligation id: COP14-I-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement a quality assurance programme for surgical services.', N'Surgical quality assurance programme.', NULL, NULL),
  (N'COP14-J-B2', N'Execution', N'Include surveillance of the operating theatre environment in the quality assurance programme.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP14-J-B2', N'NABH obligation id: COP14-J-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include surveillance of the operating theatre environment in the quality assurance programme.', N'OT environment surveillance.', NULL, NULL),
  (N'COP15-A-B2', N'Constraint', N'Do not conduct the organ transplant programme contrary to legal requirements or ethical principles.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP15-A-B2', N'NABH obligation id: COP15-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Do not conduct the organ transplant programme contrary to legal requirements or ethical principles.', N'Prohibition against unlawful or unethical transplant programme conduct.'),
  (N'COP15-B-B2', N'Execution', N'Guide transplant patient care using clinical practice guidelines appropriate to the type of transplant.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP15-B-B2', N'NABH obligation id: COP15-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Guide transplant patient care using clinical practice guidelines appropriate to the type of transplant.', N'Transplant-specific guideline-based care.', NULL, NULL),
  (N'COP15-C-B2', N'Execution', N'Provide pre-transplant education and counselling to recipients and donors through trained or qualified counsellors.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP15-C-B2', N'NABH obligation id: COP15-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide pre-transplant education and counselling to recipients and donors through trained or qualified counsellors.', N'Pre-transplant education and counselling.', NULL, NULL),
  (N'COP15-D-B2', N'Execution', N'Create awareness regarding organ donation.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP15-D-B2', N'NABH obligation id: COP15-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Create awareness regarding organ donation.', N'Organ donation awareness.', NULL, NULL),
  (N'COP16-A-B2', N'Execution', N'Identify and manage vulnerable patients.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP16-A-B2', N'NABH obligation id: COP16-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and manage vulnerable patients.', N'Vulnerable patient identification and management.', NULL, NULL),
  (N'COP16-B-B2', N'Execution', N'Identify and manage patients at risk of falls.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP16-B-B2', N'NABH obligation id: COP16-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and manage patients at risk of falls.', N'Fall-risk identification and management.', NULL, NULL),
  (N'COP16-C-B2', N'Execution', N'Identify and manage patients at risk of developing or worsening pressure ulcers.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP16-C-B2', N'NABH obligation id: COP16-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and manage patients at risk of developing or worsening pressure ulcers.', N'Pressure-ulcer risk identification and management.', NULL, NULL),
  (N'COP16-D-B2', N'Execution', N'Identify and manage patients at risk of developing deep vein thrombosis.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP16-D-B2', N'NABH obligation id: COP16-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and manage patients at risk of developing deep vein thrombosis.', N'DVT risk identification and management.', NULL, NULL),
  (N'COP16-E-B2', N'Execution', N'Identify and manage patients who need restraints.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP16-E-B2', N'NABH obligation id: COP16-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and manage patients who need restraints.', N'Restraint-needs identification and management.', NULL, NULL),
  (N'COP17-A-B2', N'Execution', N'Effectively manage patients experiencing pain.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP17-A-B2', N'NABH obligation id: COP17-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Effectively manage patients experiencing pain.', N'Pain management.', NULL, NULL),
  (N'COP17-B-B2', N'Execution', N'Screen patients for pain.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP17-B-B2', N'NABH obligation id: COP17-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Screen patients for pain.', N'Pain screening.', NULL, NULL),
  (N'COP17-C-B2', N'Execution', N'Perform detailed assessment and periodic reassessment of patients with pain.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP17-C-B2', N'NABH obligation id: COP17-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform detailed assessment and periodic reassessment of patients with pain.', N'Pain assessment and reassessment.', NULL, NULL),
  (N'COP17-D-B2', N'Execution', N'Initiate and titrate pain-alleviation measures or medications according to the patient''s need and response.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP17-D-B2', N'NABH obligation id: COP17-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Initiate and titrate pain-alleviation measures or medications according to the patient''s need and response.', N'Individualised pain relief and titration.', NULL, NULL),
  (N'COP18-A-B2', N'State', N'The scope of rehabilitation services is commensurate with the services provided by the organisation.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP18-A-B2', N'NABH obligation id: COP18-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'rehabilitation.service_scope_alignment', N'=', N'commensurate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP18-B-B2', N'Execution', N'Provide rehabilitation services in a consistent manner.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP18-B-B2', N'NABH obligation id: COP18-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide rehabilitation services in a consistent manner.', N'Consistent rehabilitation service delivery.', NULL, NULL),
  (N'COP18-C-B2', N'Execution', N'Plan rehabilitation services collaboratively among care providers.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP18-C-B2', N'NABH obligation id: COP18-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Plan rehabilitation services collaboratively among care providers.', N'Collaborative rehabilitation planning.', NULL, NULL),
  (N'COP18-D-B2', N'State', N'Adequate space for rehabilitation services is available.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP18-D-B2', N'NABH obligation id: COP18-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', N'rehabilitation.space_adequacy', N'=', N'adequate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP18-E-B2', N'Execution', N'Guide care using functional assessment and periodic reassessments, and document these assessments.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP18-E-B2', N'NABH obligation id: COP18-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Guide care using functional assessment and periodic reassessments, and document these assessments.', N'Functional assessment and reassessment.', NULL, NULL),
  (N'COP18-F-B2', N'Execution', N'Provide care in adherence to infection prevention and control and safety practices.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP18-F-B2', N'NABH obligation id: COP18-F-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide care in adherence to infection prevention and control and safety practices.', N'Deliver care in accordance with IPC and safety practices.', NULL, NULL),
  (N'COP18-G-B2', N'Execution', N'Develop, implement and periodically review rehabilitation care pathways.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP18-G-B2', N'NABH obligation id: COP18-G-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Develop, implement and periodically review rehabilitation care pathways.', N'Care pathway lifecycle.', NULL, NULL),
  (N'COP19-A-B2', N'Execution', N'Screen admitted patients for nutritional risk.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP19-A-B2', N'NABH obligation id: COP19-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Screen admitted patients for nutritional risk.', N'Nutritional risk screening.', NULL, NULL),
  (N'COP19-B-B2', N'Execution', N'Perform nutritional assessment for patients identified as at risk during screening.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP19-B-B2', N'NABH obligation id: COP19-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform nutritional assessment for patients identified as at risk during screening.', N'Risk-triggered nutritional assessment.', NULL, NULL),
  (N'COP19-C-B2', N'Execution', N'Plan and provide therapeutic diets collaboratively.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP19-C-B2', N'NABH obligation id: COP19-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Plan and provide therapeutic diets collaboratively.', N'Collaborative therapeutic diet planning and provision.', NULL, NULL),
  (N'COP19-D-B2', N'Execution', N'Provide patients with food in accordance with the written diet order.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP19-D-B2', N'NABH obligation id: COP19-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide patients with food in accordance with the written diet order.', N'Diet order compliance.', NULL, NULL),
  (N'COP19-E-B2', N'Execution', N'Educate families who provide food about the patient''s diet limitations.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP19-E-B2', N'NABH obligation id: COP19-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Educate families who provide food about the patient''s diet limitations.', N'Family education where family provides food.', NULL, NULL),
  (N'COP20-A-B2', N'Execution', N'Provide end-of-life care consistently across the organisation.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP20-A-B2', N'NABH obligation id: COP20-A-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide end-of-life care consistently across the organisation.', N'Consistent end-of-life care.', NULL, NULL),
  (N'COP20-B-B2', N'Execution', N'Use a multi-professional approach to provide end-of-life care.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP20-B-B2', N'NABH obligation id: COP20-B-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use a multi-professional approach to provide end-of-life care.', N'Multi-professional care.', NULL, NULL),
  (N'COP20-C-B2', N'Constraint', N'Do not provide end-of-life care contrary to legal requirements.', N'Revised after source-based QA against NABH 6th Edition, COP.10–COP.20. Draft operational interpretation; hospital subject-matter review required.', N'NABH 6th Edition, COP20-C-B2', N'NABH obligation id: COP20-C-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA revision. Source Objective Element remains unchanged. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'Do not provide end-of-life care contrary to legal requirements.', N'Prohibition against legally non-compliant end-of-life care.'),
  (N'COP20-D-B2', N'Execution', N'Identify and address the unique needs of the patient and family during end-of-life care.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP20-D-B2', N'NABH obligation id: COP20-D-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and address the unique needs of the patient and family during end-of-life care.', N'Patient and family needs identification and response.', NULL, NULL),
  (N'COP20-E-B2', N'Execution', N'Provide symptomatic treatment and, where appropriate, measures to alleviate pain.', N'Draft semantic extraction from complete NABH Objective Element; category and operational wording require clinical/subject-matter review. No additional numerical threshold inferred.', N'NABH 6th Edition, COP20-E-B2', N'NABH obligation id: COP20-E-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2. Source text retained verbatim in Source Statements. Not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide symptomatic treatment and, where appropriate, measures to alleviate pain.', N'Symptom management and pain alleviation.', NULL, NULL),
  (N'COP12-C2-B2', N'State', N'Persons administering procedural sedation are trained.', N'Separate training condition; one condition per State obligation.', N'NABH 6th Edition, COP12-C2-B2', N'NABH obligation id: COP12-C2-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA decomposition. Derived from intact source element; not an official NABH interpretation.', N'clinical_team.sedation_administrator_training_status', N'=', N'trained', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP12-H2-B2', N'State', N'Workforce to manage patients who enter a deeper-than-intended level of sedation is available.', N'Separate workforce condition; one condition per State obligation.', N'NABH 6th Edition, COP12-H2-B2', N'NABH obligation id: COP12-H2-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA decomposition. Derived from intact source element; not an official NABH interpretation.', N'sedation.rescue_workforce_available', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP14-H2-B2', N'State', N'Appropriate operating-theatre equipment is available.', N'Separate resource condition; one condition per State obligation.', N'NABH 6th Edition, COP14-H2-B2', N'NABH obligation id: COP14-H2-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA decomposition. Derived from intact source element; not an official NABH interpretation.', N'operating_theatre.equipment_status', N'=', N'appropriate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP14-H3-B2', N'State', N'Appropriate operating-theatre instruments are available.', N'Separate resource condition; one condition per State obligation.', N'NABH 6th Edition, COP14-H3-B2', N'NABH obligation id: COP14-H3-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA decomposition. Derived from intact source element; not an official NABH interpretation.', N'operating_theatre.instruments_status', N'=', N'appropriate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP14-H4-B2', N'State', N'Appropriate operating-theatre supplies are available.', N'Separate resource condition; one condition per State obligation.', N'NABH 6th Edition, COP14-H4-B2', N'NABH obligation id: COP14-H4-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA decomposition. Derived from intact source element; not an official NABH interpretation.', N'operating_theatre.supplies_status', N'=', N'appropriate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'COP18-D2-B2', N'State', N'Adequate equipment for rehabilitation services is available.', N'Separate equipment condition; one condition per State obligation.', N'NABH 6th Edition, COP18-D2-B2', N'NABH obligation id: COP18-D2-B2
Review status: Draft – human review required
Reviewer notes: COP batch 2 QA decomposition. Derived from intact source element; not an official NABH interpretation.', N'rehabilitation.equipment_adequacy', N'=', N'adequate', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM1-A', N'Execution', N'Implement written guidance governing pharmacy services and medication management.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM1-A', N'NABH obligation id: MOM1-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Implement written guidance governing pharmacy services and medication management.', NULL, NULL, NULL),
  (N'MOM1-B', N'Execution', N'Establish and operate a multidisciplinary committee to guide the formulation and implementation of pharmacy services and medication management.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM1-B', N'NABH obligation id: MOM1-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Establish and operate a multidisciplinary committee to guide the formulation and implementation of pharmacy services and medication management.', NULL, NULL, NULL),
  (N'MOM1-C', N'Execution', N'Review and update medication-management processes through the multidisciplinary committee.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM1-C', N'NABH obligation id: MOM1-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Review and update medication-management processes through the multidisciplinary committee.', NULL, NULL, NULL),
  (N'MOM1-D', N'Execution', N'Maintain and follow a documented contingency procedure for obtaining medications when the pharmacy is closed or stock is unavailable.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM1-D', N'NABH obligation id: MOM1-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Maintain and follow a documented contingency procedure for obtaining medications when the pharmacy is closed or stock is unavailable.', NULL, NULL, NULL),
  (N'MOM1-E', N'Execution', N'Communicate key changes in pharmacy services and medication management to relevant staff to support uninterrupted and safe care.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM1-E', N'NABH obligation id: MOM1-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Communicate key changes in pharmacy services and medication management to relevant staff to support uninterrupted and safe care.', NULL, NULL, NULL),
  (N'MOM2-A', N'Execution', N'Develop the hospital formulary collaboratively through the multidisciplinary committee, aligning medication selection with patient needs and the organisation’s clinical-service scope.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM2-A', N'NABH obligation id: MOM2-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Develop the hospital formulary collaboratively through the multidisciplinary committee, aligning medication selection with patient needs and the organisation’s clinical-service scope.', NULL, NULL, NULL),
  (N'MOM2-B', N'Execution', N'Review and update the hospital formulary collaboratively at least annually.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM2-B', N'NABH obligation id: MOM2-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Review and update the hospital formulary collaboratively at least annually.', NULL, NULL, NULL),
  (N'MOM2-C', N'State', N'Maintain a current hospital formulary accessible to clinicians.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM2-C', N'NABH obligation id: MOM2-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medication.formulary.current', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM2-D', N'Execution', N'Ensure clinicians prescribe and use medications in accordance with the current hospital formulary.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM2-D', N'NABH obligation id: MOM2-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Ensure clinicians prescribe and use medications in accordance with the current hospital formulary.', NULL, NULL, NULL),
  (N'MOM2-E', N'Execution', N'Follow the defined procedure for acquiring medications included in the formulary.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM2-E', N'NABH obligation id: MOM2-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Follow the defined procedure for acquiring medications included in the formulary.', NULL, NULL, NULL),
  (N'MOM2-F', N'Execution', N'Follow the defined procedure for obtaining medications not included in the formulary.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM2-F', N'NABH obligation id: MOM2-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Follow the defined procedure for obtaining medications not included in the formulary.', NULL, NULL, NULL),
  (N'MOM3-A', N'State', N'Maintain medication storage areas in clean, safe and secure conditions in accordance with manufacturer recommendations.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM3-A', N'NABH obligation id: MOM3-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medication.storage_conditions', N'=', N'compliant', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM3-B', N'Execution', N'Apply inventory-control practices to medication storage throughout the organisation.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM3-B', N'NABH obligation id: MOM3-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply inventory-control practices to medication storage throughout the organisation.', NULL, NULL, NULL),
  (N'MOM3-C', N'State', N'Maintain an organisation-defined and updated list of high-risk medications.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM3-C', N'NABH obligation id: MOM3-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medication.high_risk_list', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM3-D', N'Execution', N'Store high-risk medications in locations where they are clinically required.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM3-D', N'NABH obligation id: MOM3-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Store high-risk medications in locations where they are clinically required.', NULL, NULL, NULL),
  (N'MOM3-E', N'Execution', N'Physically segregate high-risk medications, including look-alike/sound-alike medicines and different concentrations of the same medicine.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM3-E', N'NABH obligation id: MOM3-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Physically segregate high-risk medications, including look-alike/sound-alike medicines and different concentrations of the same medicine.', NULL, NULL, NULL),
  (N'MOM3-F', N'State', N'Maintain a defined list of emergency medications and store them uniformly.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM3-F', N'NABH obligation id: MOM3-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medication.emergency_list', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM3-G', N'State', N'Ensure emergency medications remain available at all times and replenish them promptly after use.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM3-G', N'NABH obligation id: MOM3-G
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medication.emergency_stock.available', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM4-A', N'Execution', N'Prescribe medications in accordance with good practices and applicable rational-prescribing guidelines.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-A', N'NABH obligation id: MOM4-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Prescribe medications in accordance with good practices and applicable rational-prescribing guidelines.', NULL, NULL, NULL),
  (N'MOM4-B', N'Execution', N'Apply the organisation’s determined minimum requirements to every medication prescription.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-B', N'NABH obligation id: MOM4-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply the organisation’s determined minimum requirements to every medication prescription.', NULL, NULL, NULL),
  (N'MOM4-C', N'Execution', N'Ascertain and document drug allergies and previous adverse drug reactions before prescribing.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-C', N'NABH obligation id: MOM4-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Ascertain and document drug allergies and previous adverse drug reactions before prescribing.', NULL, NULL, NULL),
  (N'MOM4-D', N'Execution', N'Operate a mechanism that assists clinicians in selecting and prescribing appropriate medications.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-D', N'NABH obligation id: MOM4-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Operate a mechanism that assists clinicians in selecting and prescribing appropriate medications.', NULL, NULL, NULL),
  (N'MOM4-E', N'Execution', N'Perform medication reconciliation at patient-care transition points.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-E', N'NABH obligation id: MOM4-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Perform medication reconciliation at patient-care transition points.', NULL, NULL, NULL),
  (N'MOM4-F', N'Execution', N'Implement verbal medication orders using safeguards that support safe medication management.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-F', N'NABH obligation id: MOM4-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Implement verbal medication orders using safeguards that support safe medication management.', NULL, NULL, NULL),
  (N'MOM4-G', N'Execution', N'Audit medication orders and prescriptions to assess safe and rational prescribing.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-G', N'NABH obligation id: MOM4-G
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Audit medication orders and prescriptions to assess safe and rational prescribing.', NULL, NULL, NULL),
  (N'MOM4-H', N'Execution', N'Implement corrective and/or preventive actions, where appropriate, based on prescription-audit findings.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM4-H', N'NABH obligation id: MOM4-H
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Implement corrective and/or preventive actions, where appropriate, based on prescription-audit findings.', NULL, NULL, NULL),
  (N'MOM5-A', N'State', N'Restrict medication-order writing permissions to personnel authorised under applicable law and organisational rules.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM5-A', N'NABH obligation id: MOM5-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medication.order_writer.authorisation', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM5-B', N'Execution', N'Record medication orders in the designated uniform location in the medical record, together with the patient’s name and unique identification number.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM5-B', N'NABH obligation id: MOM5-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Record medication orders in the designated uniform location in the medical record, together with the patient’s name and unique identification number.', NULL, NULL, NULL),
  (N'MOM5-C', N'Execution', N'Ensure each medication order is legible, dated, timed and signed.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM5-C', N'NABH obligation id: MOM5-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Ensure each medication order is legible, dated, timed and signed.', NULL, NULL, NULL),
  (N'MOM5-D', N'Execution', N'Ensure medication orders specify the medicine name, route, strength and frequency or time of administration.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM5-D', N'NABH obligation id: MOM5-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Ensure medication orders specify the medicine name, route, strength and frequency or time of administration.', NULL, NULL, NULL),
  (N'MOM6-A', N'Execution', N'Dispense medications using the organisation’s approved medication-dispensing safety process.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM6-A', N'NABH obligation id: MOM6-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Dispense medications using the organisation’s approved medication-dispensing safety process.', NULL, NULL, NULL),
  (N'MOM6-B', N'Execution', N'Apply and document an effective process for medication recalls.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM6-B', N'NABH obligation id: MOM6-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply and document an effective process for medication recalls.', NULL, NULL, NULL),
  (N'MOM6-C', N'Execution', N'Identify and manage near-expiry medications under the organisation’s defined process.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM6-C', N'NABH obligation id: MOM6-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Identify and manage near-expiry medications under the organisation’s defined process.', NULL, NULL, NULL),
  (N'MOM6-D', N'Execution', N'Label dispensed medications in accordance with the approved labelling process.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM6-D', N'NABH obligation id: MOM6-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Label dispensed medications in accordance with the approved labelling process.', NULL, NULL, NULL),
  (N'MOM6-E', N'Execution', N'Verify high-risk medication orders before dispensing.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM6-E', N'NABH obligation id: MOM6-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Verify high-risk medication orders before dispensing.', NULL, NULL, NULL),
  (N'MOM6-F', N'Execution', N'Apply a defined process for medication returned to the pharmacy.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM6-F', N'NABH obligation id: MOM6-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply a defined process for medication returned to the pharmacy.', NULL, NULL, NULL),
  (N'MOM7-A', N'State', N'Limit medication administration to persons legally permitted and appropriately authorised to administer medications.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM7-A', N'NABH obligation id: MOM7-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medication.administrator.legal_authorisation', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM7-B', N'Execution', N'Label a prepared medication before commencing preparation of a second drug.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-B', N'NABH obligation id: MOM7-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Label a prepared medication before commencing preparation of a second drug.', NULL, NULL, NULL),
  (N'MOM7-C', N'Execution', N'Identify the patient before each medication administration.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-C', N'NABH obligation id: MOM7-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Identify the patient before each medication administration.', NULL, NULL, NULL),
  (N'MOM7-D', N'Execution', N'Verify the medication against the medication order and physically inspect it before administration.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-D', N'NABH obligation id: MOM7-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Verify the medication against the medication order and physically inspect it before administration.', NULL, NULL, NULL),
  (N'MOM7-E', N'Execution', N'Verify the medication strength against the order before administration.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-E', N'NABH obligation id: MOM7-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Verify the medication strength against the order before administration.', NULL, NULL, NULL),
  (N'MOM7-F', N'Execution', N'Verify the route of administration against the order before administration.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-F', N'NABH obligation id: MOM7-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Verify the route of administration against the order before administration.', NULL, NULL, NULL),
  (N'MOM7-G', N'Execution', N'Verify the administration timing against the order before administration.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-G', N'NABH obligation id: MOM7-G
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Verify the administration timing against the order before administration.', NULL, NULL, NULL),
  (N'MOM7-H', N'Execution', N'Implement safeguards to prevent catheter and tubing misconnections during medication administration.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-H', N'NABH obligation id: MOM7-H
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Implement safeguards to prevent catheter and tubing misconnections during medication administration.', NULL, NULL, NULL),
  (N'MOM7-I', N'Execution', N'Document each medication administration in the patient record.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-I', N'NABH obligation id: MOM7-I
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Document each medication administration in the patient record.', NULL, NULL, NULL),
  (N'MOM7-J', N'Execution', N'Apply defined controls governing patient self-administration of medications.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-J', N'NABH obligation id: MOM7-J
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply defined controls governing patient self-administration of medications.', NULL, NULL, NULL),
  (N'MOM7-K', N'Execution', N'Apply defined controls governing medications brought into the organisation by patients.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM7-K', N'NABH obligation id: MOM7-K
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply defined controls governing medications brought into the organisation by patients.', NULL, NULL, NULL),
  (N'MOM8-A', N'Execution', N'Monitor patients after medication administration in accordance with the organisation’s defined monitoring process.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM8-A', N'NABH obligation id: MOM8-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Monitor patients after medication administration in accordance with the organisation’s defined monitoring process.', NULL, NULL, NULL),
  (N'MOM8-B', N'Execution', N'Review monitoring findings and change medications where clinically appropriate.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM8-B', N'NABH obligation id: MOM8-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Review monitoring findings and change medications where clinically appropriate.', NULL, NULL, NULL),
  (N'MOM8-C', N'Execution', N'Capture near misses, medication errors and adverse drug reactions through the organisation’s reporting mechanism.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM8-C', N'NABH obligation id: MOM8-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Capture near misses, medication errors and adverse drug reactions through the organisation’s reporting mechanism.', NULL, NULL, NULL),
  (N'MOM8-D', N'Execution', N'Report near misses, medication errors and adverse drug reactions within the organisation’s specified time frame.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM8-D', N'NABH obligation id: MOM8-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Report near misses, medication errors and adverse drug reactions within the organisation’s specified time frame.', NULL, NULL, NULL),
  (N'MOM8-E', N'Execution', N'Collect and analyse data on near misses, medication errors and adverse drug reactions.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM8-E', N'NABH obligation id: MOM8-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Collect and analyse data on near misses, medication errors and adverse drug reactions.', NULL, NULL, NULL),
  (N'MOM8-F', N'Execution', N'Implement corrective and/or preventive actions based on analysis of medication-safety events.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM8-F', N'NABH obligation id: MOM8-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Implement corrective and/or preventive actions based on analysis of medication-safety events.', NULL, NULL, NULL),
  (N'MOM9-A', N'Execution', N'Apply safe-use controls to narcotic drugs, psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM9-A', N'NABH obligation id: MOM9-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply safe-use controls to narcotic drugs, psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals.', NULL, NULL, NULL),
  (N'MOM9-B', N'Execution', N'Ensure narcotic drugs, psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals are prescribed by appropriate caregivers.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM9-B', N'NABH obligation id: MOM9-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Ensure narcotic drugs, psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals are prescribed by appropriate caregivers.', NULL, NULL, NULL),
  (N'MOM9-C', N'State', N'Maintain secure storage for narcotic drugs, psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM9-C', N'NABH obligation id: MOM9-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'controlled_medication.storage_security', N'=', N'secure', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM9-D', N'Execution', N'Ensure chemotherapy and radio-pharmaceuticals are prepared safely and properly and administered by qualified personnel.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM9-D', N'NABH obligation id: MOM9-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Ensure chemotherapy and radio-pharmaceuticals are prepared safely and properly and administered by qualified personnel.', NULL, NULL, NULL),
  (N'MOM9-E', N'Execution', N'Maintain proper records of the use, administration and disposal of narcotic drugs, psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM9-E', N'NABH obligation id: MOM9-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Maintain proper records of the use, administration and disposal of narcotic drugs, psychotropic substances, chemotherapeutic agents and radio-pharmaceuticals.', NULL, NULL, NULL),
  (N'MOM10-A', N'Execution', N'Select and use each implantable prosthesis and medical device based on item-specific scientific criteria and recognised national/international guidelines or approvals.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM10-A', N'NABH obligation id: MOM10-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Select and use each implantable prosthesis and medical device based on item-specific scientific criteria and recognised national/international guidelines or approvals.', NULL, NULL, NULL),
  (N'MOM10-B', N'Execution', N'Implement the organisation’s defined mechanism governing the use of implantable prostheses and medical devices.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM10-B', N'NABH obligation id: MOM10-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Implement the organisation’s defined mechanism governing the use of implantable prostheses and medical devices.', NULL, NULL, NULL),
  (N'MOM10-C', N'Execution', N'Counsel the patient and family on use of the implantable prosthesis or medical device, including applicable precautions.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM10-C', N'NABH obligation id: MOM10-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Counsel the patient and family on use of the implantable prosthesis or medical device, including applicable precautions.', NULL, NULL, NULL),
  (N'MOM10-D', N'Execution', N'Record the batch and serial number of each implantable prosthesis and medical device in the patient medical record, master logbook and discharge summary.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM10-D', N'NABH obligation id: MOM10-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Record the batch and serial number of each implantable prosthesis and medical device in the patient medical record, master logbook and discharge summary.', NULL, NULL, NULL),
  (N'MOM10-E', N'Execution', N'Apply and document an effective recall process for implantable prostheses and medical devices.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM10-E', N'NABH obligation id: MOM10-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply and document an effective recall process for implantable prostheses and medical devices.', NULL, NULL, NULL),
  (N'MOM11-A', N'Execution', N'Acquire medical supplies and consumables in accordance with the organisation’s defined acquisition process.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM11-A', N'NABH obligation id: MOM11-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Acquire medical supplies and consumables in accordance with the organisation’s defined acquisition process.', NULL, NULL, NULL),
  (N'MOM11-B', N'Execution', N'Use medical supplies and consumables safely, where applicable.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM11-B', N'NABH obligation id: MOM11-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Use medical supplies and consumables safely, where applicable.', NULL, NULL, NULL),
  (N'MOM11-C', N'State', N'Maintain medical supplies and consumables in clean, safe and secure storage conditions in accordance with manufacturer recommendations.', N'Represents a continuing organisational condition that must remain in force; attribute/value are proposed GRAC representations, not NABH-specified system fields.', N'NABH 6th Edition, MOM11-C', N'NABH obligation id: MOM11-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', N'medical_supplies.storage_conditions', N'=', N'compliant', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'MOM11-D', N'Execution', N'Apply sound inventory-control practices to storage of medical supplies and consumables.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM11-D', N'NABH obligation id: MOM11-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Apply sound inventory-control practices to storage of medical supplies and consumables.', NULL, NULL, NULL),
  (N'MOM11-E', N'Execution', N'Verify and document the condition of medical supplies and consumables through the organisation’s defined mechanism.', N'Represents an action, process or activity required to implement the source Objective Element.', N'NABH 6th Edition, MOM11-E', N'NABH obligation id: MOM11-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation and evidence with hospital pharmacy/clinical stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Verify and document the condition of medical supplies and consumables through the organisation’s defined mechanism.', NULL, NULL, NULL),
  (N'PRE1-A', N'Execution', N'Patient and family rights and responsibilities are documented, displayed, and they are made aware of the same.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE1-A', N'NABH obligation id: PRE1-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights and responsibilities are documented, displayed, and they are made aware of the same.', NULL, NULL, NULL),
  (N'PRE1-B', N'Execution', N'Patient and family rights and responsibilities are actively promoted.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE1-B', N'NABH obligation id: PRE1-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights and responsibilities are actively promoted.', NULL, NULL, NULL),
  (N'PRE1-C', N'Execution', N'The organisation protects patient and family rights.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE1-C', N'NABH obligation id: PRE1-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The organisation protects patient and family rights.', NULL, NULL, NULL),
  (N'PRE1-D', N'State', N'The organisation has a mechanism to report a violation of patient and family rights.', N'Represents an enduring mechanism/control that must exist and remain in force. Attribute is a proposed GRAC operational representation, not a NABH-prescribed field.', N'NABH 6th Edition, PRE1-D', N'NABH obligation id: PRE1-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', N'patient_rights.violation_reporting_mechanism', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PRE1-E', N'Execution', N'Violation of patient and family rights are monitored, analysed, and corrective / preventive action taken by the top leadership of the organisation.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE1-E', N'NABH obligation id: PRE1-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Violation of patient and family rights are monitored, analysed, and corrective / preventive action taken by the top leadership of the organisation.', NULL, NULL, NULL),
  (N'PRE2-A', N'Execution', N'Patients and family rights include respecting values and beliefs, any special preferences, cultural needs, and responding to requests for spiritual needs.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-A', N'NABH obligation id: PRE2-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patients and family rights include respecting values and beliefs, any special preferences, cultural needs, and responding to requests for spiritual needs.', NULL, NULL, NULL),
  (N'PRE2-B', N'Execution', N'Patient and family rights include respect for personal dignity and privacy during examination, procedures and treatment.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-B', N'NABH obligation id: PRE2-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include respect for personal dignity and privacy during examination, procedures and treatment.', NULL, NULL, NULL),
  (N'PRE2-C', N'Execution', N'Patient and family rights include protection from neglect or abuse.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-C', N'NABH obligation id: PRE2-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include protection from neglect or abuse.', NULL, NULL, NULL),
  (N'PRE2-D', N'State', N'Patient and family rights include treating patient information as confidential.', N'Represents an enduring mechanism/control that must exist and remain in force. Attribute is a proposed GRAC operational representation, not a NABH-prescribed field.', N'NABH 6th Edition, PRE2-D', N'NABH obligation id: PRE2-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', N'patient_information.confidentiality_controls', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PRE2-E', N'Execution', N'Respect and operationalise the patient’s right to refuse treatment, following the organisation’s applicable clinical and documentation process.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-E', N'NABH obligation id: PRE2-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Respect and operationalise the patient’s right to refuse treatment, following the organisation’s applicable clinical and documentation process.', NULL, NULL, NULL),
  (N'PRE2-F', N'Execution', N'Patient and family rights include a right to seek an additional opinion regarding clinical care.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-F', N'NABH obligation id: PRE2-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include a right to seek an additional opinion regarding clinical care.', NULL, NULL, NULL),
  (N'PRE2-G', N'Execution', N'Patient and family rights include informed consent before the transfusion of blood and blood components, anaesthesia, surgery, initiation of any research protocol and any other invasive / high-risk procedures / treatment.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-G', N'NABH obligation id: PRE2-G
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include informed consent before the transfusion of blood and blood components, anaesthesia, surgery, initiation of any research protocol and any other invasive / high-risk procedures / treatment.', NULL, NULL, NULL),
  (N'PRE2-H', N'Execution', N'Patient and family rights include a right to complain and information on how to voice a complaint.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-H', N'NABH obligation id: PRE2-H
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include a right to complain and information on how to voice a complaint.', NULL, NULL, NULL),
  (N'PRE2-I', N'Execution', N'Patient and family rights include information on the expected cost of the treatment.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-I', N'NABH obligation id: PRE2-I
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include information on the expected cost of the treatment.', NULL, NULL, NULL),
  (N'PRE2-J', N'Execution', N'Patient and family rights include access to their clinical records.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-J', N'NABH obligation id: PRE2-J
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include access to their clinical records.', NULL, NULL, NULL),
  (N'PRE2-K', N'Execution', N'Patient and family rights include information on the name of the treating doctor, care plan, progress and information on their health care needs.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-K', N'NABH obligation id: PRE2-K
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and family rights include information on the name of the treating doctor, care plan, progress and information on their health care needs.', NULL, NULL, NULL),
  (N'PRE2-L', N'Execution', N'Respect and document the patient’s decision about what care-related information may be shared with the patient and family.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE2-L', N'NABH obligation id: PRE2-L
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Respect and document the patient’s decision about what care-related information may be shared with the patient and family.', NULL, NULL, NULL),
  (N'PRE3-A', N'Execution', N'The patient and / or family members are explained about the proposed care (including the risks, benefits, alternatives), expected results and possible complications.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE3-A', N'NABH obligation id: PRE3-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The patient and / or family members are explained about the proposed care (including the risks, benefits, alternatives), expected results and possible complications.', NULL, NULL, NULL),
  (N'PRE3-B', N'Execution', N'The care plan is prepared and modified in consultation with the patient and / or family members.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE3-B', N'NABH obligation id: PRE3-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The care plan is prepared and modified in consultation with the patient and / or family members.', NULL, NULL, NULL),
  (N'PRE3-C', N'Execution', N'The patient and/or family members are informed about the results of diagnostic tests and the diagnosis.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE3-C', N'NABH obligation id: PRE3-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The patient and/or family members are informed about the results of diagnostic tests and the diagnosis.', NULL, NULL, NULL),
  (N'PRE3-D', N'Execution', N'Explain changes in the patient’s condition to the patient and/or family in a timely manner.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE3-D', N'NABH obligation id: PRE3-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Explain changes in the patient’s condition to the patient and/or family in a timely manner.', NULL, NULL, NULL),
  (N'PRE3-E', N'Execution', N'The patient and/or family members are provided multi-disciplinary counselling when appropriate.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE3-E', N'NABH obligation id: PRE3-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The patient and/or family members are provided multi-disciplinary counselling when appropriate.', NULL, NULL, NULL),
  (N'PRE4-A', N'Execution', N'The organisation obtains informed consent from the patient or family for situations where informed consent is required.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE4-A', N'NABH obligation id: PRE4-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The organisation obtains informed consent from the patient or family for situations where informed consent is required.', NULL, NULL, NULL),
  (N'PRE4-B', N'State', N'Informed consent process adheres to statutory norms.', N'Represents an enduring mechanism/control that must exist and remain in force. Attribute is a proposed GRAC operational representation, not a NABH-prescribed field.', N'NABH 6th Edition, PRE4-B', N'NABH obligation id: PRE4-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', N'informed_consent.statutory_compliance', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PRE4-C', N'Execution', N'Informed consent includes information regarding the procedure; it’s risks, benefits, alternatives and as to who will perform the procedure in a language that they can understand.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE4-C', N'NABH obligation id: PRE4-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Informed consent includes information regarding the procedure; it’s risks, benefits, alternatives and as to who will perform the procedure in a language that they can understand.', NULL, NULL, NULL),
  (N'PRE4-D', N'Execution', N'The organisation describes who can give consent when a patient is incapable of independent decision making and implements the same.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE4-D', N'NABH obligation id: PRE4-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The organisation describes who can give consent when a patient is incapable of independent decision making and implements the same.', NULL, NULL, NULL),
  (N'PRE4-E', N'Execution', N'Informed consent is taken by the person performing the procedure.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE4-E', N'NABH obligation id: PRE4-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Informed consent is taken by the person performing the procedure.', NULL, NULL, NULL),
  (N'PRE5-A', N'Execution', N'Patient and / or family are educated in a language and format that they can understand.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-A', N'NABH obligation id: PRE5-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and / or family are educated in a language and format that they can understand.', NULL, NULL, NULL),
  (N'PRE5-B', N'Execution', N'Patient and / or family are educated about the safe and effective use of medication and the potential side effects of the medication, when appropriate.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-B', N'NABH obligation id: PRE5-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and / or family are educated about the safe and effective use of medication and the potential side effects of the medication, when appropriate.', NULL, NULL, NULL),
  (N'PRE5-C', N'Execution', N'Patient and / or family are educated about food-drug interaction.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-C', N'NABH obligation id: PRE5-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and / or family are educated about food-drug interaction.', NULL, NULL, NULL),
  (N'PRE5-D', N'Execution', N'Patient and / or family are educated about diet and nutrition.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-D', N'NABH obligation id: PRE5-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and / or family are educated about diet and nutrition.', NULL, NULL, NULL),
  (N'PRE5-E', N'Execution', N'Patient and / or family are educated about immunisations.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-E', N'NABH obligation id: PRE5-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and / or family are educated about immunisations.', NULL, NULL, NULL),
  (N'PRE5-F', N'Execution', N'Patient and /or family are educated on various pain management techniques, when appropriate.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-F', N'NABH obligation id: PRE5-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and /or family are educated on various pain management techniques, when appropriate.', NULL, NULL, NULL),
  (N'PRE5-G', N'Execution', N'Patient and/or family are educated about their specific disease process, complications and prevention strategies.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-G', N'NABH obligation id: PRE5-G
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and/or family are educated about their specific disease process, complications and prevention strategies.', NULL, NULL, NULL),
  (N'PRE5-H', N'Execution', N'Patient and/or family are educated about preventing healthcare associated infections.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-H', N'NABH obligation id: PRE5-H
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and/or family are educated about preventing healthcare associated infections.', NULL, NULL, NULL),
  (N'PRE5-I', N'Execution', N'Identify patients’ and/or family members’ special educational needs and address those needs.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-I', N'NABH obligation id: PRE5-I
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Identify patients’ and/or family members’ special educational needs and address those needs.', NULL, NULL, NULL),
  (N'PRE5-J', N'Execution', N'The organisation has a mechanism to promote patient engagement to enhance clinical outcomes, safety and quality.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE5-J', N'NABH obligation id: PRE5-J
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The organisation has a mechanism to promote patient engagement to enhance clinical outcomes, safety and quality.', NULL, NULL, NULL),
  (N'PRE6-A', N'Execution', N'The patient and / or family members are made aware of the pricing policy in different settings (out-patient, emergency, ICU and in-patient).', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE6-A', N'NABH obligation id: PRE6-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The patient and / or family members are made aware of the pricing policy in different settings (out-patient, emergency, ICU and in-patient).', NULL, NULL, NULL),
  (N'PRE6-B', N'State', N'The relevant tariff list is available to patients.', N'Represents an enduring mechanism/control that must exist and remain in force. Attribute is a proposed GRAC operational representation, not a NABH-prescribed field.', N'NABH 6th Edition, PRE6-B', N'NABH obligation id: PRE6-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', N'patient_tariff_list.availability', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PRE6-C', N'Execution', N'The patient and/or family members are explained about the expected costs.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE6-C', N'NABH obligation id: PRE6-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The patient and/or family members are explained about the expected costs.', NULL, NULL, NULL),
  (N'PRE6-D', N'Execution', N'Patient and/or family are informed about the financial implications when there is a change in the care plan.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE6-D', N'NABH obligation id: PRE6-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and/or family are informed about the financial implications when there is a change in the care plan.', NULL, NULL, NULL),
  (N'PRE7-A', N'State', N'The organisation has a mechanism to capture feedback from patients, which includes patient satisfaction.', N'Represents an enduring mechanism/control that must exist and remain in force. Attribute is a proposed GRAC operational representation, not a NABH-prescribed field.', N'NABH 6th Edition, PRE7-A', N'NABH obligation id: PRE7-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', N'patient_feedback.mechanism', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PRE7-B', N'State', N'The organisation has a mechanism to capture the patient experience.', N'Represents an enduring mechanism/control that must exist and remain in force. Attribute is a proposed GRAC operational representation, not a NABH-prescribed field.', N'NABH 6th Edition, PRE7-B', N'NABH obligation id: PRE7-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', N'patient_experience.mechanism', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PRE7-C', N'Execution', N'The organisation redress patient complaints as per the defined mechanism.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE7-C', N'NABH obligation id: PRE7-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The organisation redress patient complaints as per the defined mechanism.', NULL, NULL, NULL),
  (N'PRE7-D', N'Execution', N'Patient and / or family members are made aware of the procedure for giving feedback and / or lodging complaints.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE7-D', N'NABH obligation id: PRE7-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Patient and / or family members are made aware of the procedure for giving feedback and / or lodging complaints.', NULL, NULL, NULL),
  (N'PRE7-E', N'Execution', N'Review and/or analyse patient feedback and complaints within the organisation’s defined time frame.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE7-E', N'NABH obligation id: PRE7-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Review and/or analyse patient feedback and complaints within the organisation’s defined time frame.', NULL, NULL, NULL),
  (N'PRE7-F', N'Execution', N'Take corrective and/or preventive action based on feedback and complaint analysis, where appropriate.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE7-F', N'NABH obligation id: PRE7-F
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Take corrective and/or preventive action based on feedback and complaint analysis, where appropriate.', NULL, NULL, NULL),
  (N'PRE8-A', N'Execution', N'Communication with the patients and / or families is done effectively.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE8-A', N'NABH obligation id: PRE8-A
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Communication with the patients and / or families is done effectively.', NULL, NULL, NULL),
  (N'PRE8-B', N'Execution', N'The organisation shall identify special situations where enhanced communication with patients and / or families would be required.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE8-B', N'NABH obligation id: PRE8-B
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'The organisation shall identify special situations where enhanced communication with patients and / or families would be required.', NULL, NULL, NULL),
  (N'PRE8-C', N'Execution', N'Enhanced communication with the patients and/or families is done effectively.', N'Draft semantic interpretation of the intact NABH Objective Element; validate against hospital workflows and evidence.', N'NABH 6th Edition, PRE8-C', N'NABH obligation id: PRE8-C
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, N'Enhanced communication with the patients and/or families is done effectively.', NULL, NULL, NULL),
  (N'PRE8-D', N'Constraint', N'The organisation ensures that there is no unacceptable communication.', N'Express prohibition/negative boundary: unacceptable communication must not occur. Define unacceptable communication through approved hospital policy; do not invent a universal list.', N'NABH 6th Edition, PRE8-D', N'NABH obligation id: PRE8-D
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'The organisation ensures that there is no unacceptable communication.', NULL),
  (N'PRE8-E', N'State', N'The organisation has a system to monitor and review the implementation of effective communication.', N'Represents an enduring mechanism/control that must exist and remain in force. Attribute is a proposed GRAC operational representation, not a NABH-prescribed field.', N'NABH 6th Edition, PRE8-E', N'NABH obligation id: PRE8-E
Review status: Draft – SME validation required
Reviewer notes: Validate operational interpretation, accountable role, workflow and evidence with hospital stakeholders.', N'patient_communication.review_mechanism', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-01-A', N'State', N'Maintain a documented infection prevention and control programme aimed at preventing and reducing healthcare-associated infection risk in the hospital.', N'The programme must remain documented and in force.', N'NABH 6th Edition, IPC-01-A', N'NABH obligation id: IPC-01-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.programme_documented', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-01-B', N'Execution', N'Identify high-risk activities and maintain written guidance to prevent and manage infections associated with those activities.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-01-B', N'NABH obligation id: IPC-01-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Identify high-risk activities and maintain written guidance to prevent and manage infections associated with those activities.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-01-C', N'State', N'Review and update the infection prevention and control programme at least annually.', N'Annual review cadence is explicit in the source; represented as a controlled state requiring evidence of current annual review.', N'NABH 6th Edition, IPC-01-C', N'NABH obligation id: IPC-01-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.programme_review_frequency', N'=', N'annual', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-01-D', N'Execution', N'Review the infection prevention and control programme using an infection prevention and control assessment tool.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-01-D', N'NABH obligation id: IPC-01-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Review the infection prevention and control programme using an infection prevention and control assessment tool.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-01-E', N'State', N'Establish a multidisciplinary infection prevention and control committee and coordinate IPC activities through it.', N'A multidisciplinary IPC committee must exist.', N'NABH 6th Edition, IPC-01-E', N'NABH obligation id: IPC-01-E
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.committee_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-01-F', N'State', N'Establish an infection prevention and control team and assign it responsibility for coordinating implementation of IPC activities.', N'An IPC team must exist.', N'NABH 6th Edition, IPC-01-F', N'NABH obligation id: IPC-01-F
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.team_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-01-G', N'State', N'Designate an infection prevention and control officer as part of the IPC team.', N'Designation of an IPC officer is a continuing organisational condition.', N'NABH 6th Edition, IPC-01-G', N'NABH obligation id: IPC-01-G
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.officer_designated', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-01-H', N'State', N'Designate infection prevention and control nurse(s) as part of the IPC team.', N'Designation of IPC nurse(s) is a continuing organisational condition.', N'NABH 6th Edition, IPC-01-H', N'NABH obligation id: IPC-01-H
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.nurse_designated', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-01-I', N'Execution', N'Implement community-focused information, education and communication activities for infection prevention and control.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-01-I', N'NABH obligation id: IPC-01-I
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement community-focused information, education and communication activities for infection prevention and control.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-01-J', N'Execution', N'Participate in the management of community outbreaks.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-01-J', N'NABH obligation id: IPC-01-J
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Participate in the management of community outbreaks.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-02-A', N'Execution', N'Provide the resources required for the IPC programme, including adequate allocation in the annual budget.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-02-A', N'NABH obligation id: IPC-02-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Provide the resources required for the IPC programme, including adequate allocation in the annual budget.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-02-B', N'Execution', N'Make appropriate personal protective equipment, soaps and disinfectants available and ensure their correct use.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-02-B', N'NABH obligation id: IPC-02-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Make appropriate personal protective equipment, soaps and disinfectants available and ensure their correct use.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-02-C', N'Execution', N'Provide accessible and adequate hand-hygiene facilities in all patient-care areas.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-02-C', N'NABH obligation id: IPC-02-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Provide accessible and adequate hand-hygiene facilities in all patient-care areas.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-02-D', N'State', N'Make isolation or barrier-nursing facilities available.', N'Availability of isolation/barrier nursing facilities is a continuing condition.', N'NABH 6th Edition, IPC-02-D', N'NABH obligation id: IPC-02-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.isolation_facilities_available', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-03-A', N'Execution', N'Apply standard precautions consistently across the organisation.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-03-A', N'NABH obligation id: IPC-03-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Apply standard precautions consistently across the organisation.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-03-B', N'Execution', N'Apply hand-hygiene guidelines.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-03-B', N'NABH obligation id: IPC-03-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Apply hand-hygiene guidelines.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-03-C', N'Execution', N'Apply transmission-based precautions.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-03-C', N'NABH obligation id: IPC-03-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Apply transmission-based precautions.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-03-D', N'Execution', N'Apply safe injection and infusion practices.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-03-D', N'NABH obligation id: IPC-03-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Apply safe injection and infusion practices.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-03-E', N'State', N'Establish and document an appropriate antimicrobial usage policy.', N'The antimicrobial usage policy must be established and documented.', N'NABH 6th Edition, IPC-03-E', N'NABH obligation id: IPC-03-E
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'antimicrobial.policy_documented', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-03-F', N'Execution', N'Implement an antimicrobial stewardship programme and monitor antimicrobial-agent use.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-03-F', N'NABH obligation id: IPC-03-F
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement an antimicrobial stewardship programme and monitor antimicrobial-agent use.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-04-A', N'State', N'Provide appropriate engineering controls to prevent infections in support services.', N'Appropriate engineering controls must remain available.', N'NABH 6th Edition, IPC-04-A', N'NABH obligation id: IPC-04-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'infection_control.engineering_controls_available', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-04-B', N'Execution', N'Design and implement a plan to reduce infection risk during construction and renovation.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-04-B', N'NABH obligation id: IPC-04-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Design and implement a plan to reduce infection risk during construction and renovation.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-04-C', N'Execution', N'Follow established housekeeping procedures.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-04-C', N'NABH obligation id: IPC-04-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Follow established housekeeping procedures.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-04-D', N'Execution', N'Handle biomedical waste appropriately and safely.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-04-D', N'NABH obligation id: IPC-04-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Handle biomedical waste appropriately and safely.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-04-E', N'Execution', N'Follow laundry and linen management processes.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-04-E', N'NABH obligation id: IPC-04-E
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Follow laundry and linen management processes.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-04-F', N'Execution', N'Follow kitchen sanitation and food-handling requirements.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-04-F', N'NABH obligation id: IPC-04-F
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Follow kitchen sanitation and food-handling requirements.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-05-A', N'Execution', N'Implement actions to prevent catheter-associated urinary tract infections.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-05-A', N'NABH obligation id: IPC-05-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement actions to prevent catheter-associated urinary tract infections.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-05-B', N'Execution', N'Implement actions to prevent ventilator-associated pneumonia.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-05-B', N'NABH obligation id: IPC-05-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement actions to prevent ventilator-associated pneumonia.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-05-C', N'Execution', N'Implement actions to prevent central-line-associated bloodstream infections.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-05-C', N'NABH obligation id: IPC-05-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement actions to prevent central-line-associated bloodstream infections.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-05-D', N'Execution', N'Implement actions to prevent surgical-site infections.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-05-D', N'NABH obligation id: IPC-05-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement actions to prevent surgical-site infections.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-A', N'Execution', N'Track and analyse infection risks, rates and trends within the surveillance programme.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-A', N'NABH obligation id: IPC-06-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Track and analyse infection risks, rates and trends within the surveillance programme.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-B', N'Execution', N'Have the IPC team regularly verify surveillance data.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-B', N'NABH obligation id: IPC-06-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Have the IPC team regularly verify surveillance data.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-C', N'Execution', N'Direct surveillance towards identified high-risk activities.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-C', N'NABH obligation id: IPC-06-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Direct surveillance towards identified high-risk activities.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-D', N'Execution', N'Monitor compliance with hand-hygiene guidelines through surveillance.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-D', N'NABH obligation id: IPC-06-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Monitor compliance with hand-hygiene guidelines through surveillance.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-E', N'Execution', N'Use surveillance mechanisms to capture occurrences of multidrug-resistant organisms.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-E', N'NABH obligation id: IPC-06-E
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Use surveillance mechanisms to capture occurrences of multidrug-resistant organisms.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-F', N'Execution', N'Monitor the effectiveness of housekeeping services through surveillance.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-F', N'NABH obligation id: IPC-06-F
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Monitor the effectiveness of housekeeping services through surveillance.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-G', N'Execution', N'Provide surveillance-data feedback regularly to the appropriate healthcare provider.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-G', N'NABH obligation id: IPC-06-G
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Provide surveillance-data feedback regularly to the appropriate healthcare provider.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-H', N'Execution', N'Identify infection outbreaks and take appropriate action to control them.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-H', N'NABH obligation id: IPC-06-H
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Identify infection outbreaks and take appropriate action to control them.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-06-I', N'Execution', N'Analyse surveillance data and take appropriate corrective and preventive actions.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-06-I', N'NABH obligation id: IPC-06-I
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Analyse surveillance data and take appropriate corrective and preventive actions.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-07-A', N'State', N'Provide adequate space and appropriate zoning for sterilisation activities.', N'Adequate space and appropriate zoning must remain available.', N'NABH 6th Edition, IPC-07-A', N'NABH obligation id: IPC-07-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'sterilisation.space_and_zoning_adequate', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-07-B', N'Execution', N'Perform cleaning, packing, disinfection and/or sterilisation, storage and issue of items in accordance with written guidance.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-07-B', N'NABH obligation id: IPC-07-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Perform cleaning, packing, disinfection and/or sterilisation, storage and issue of items in accordance with written guidance.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-07-C', N'Execution', N'Reprocess instruments, equipment and devices in accordance with written guidance.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-07-C', N'NABH obligation id: IPC-07-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Reprocess instruments, equipment and devices in accordance with written guidance.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-07-D', N'Execution', N'Carry out and document regular validation tests for sterilisation.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-07-D', N'NABH obligation id: IPC-07-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Carry out and document regular validation tests for sterilisation.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-07-E', N'Execution', N'Implement the established recall procedure when a breakdown in the sterilisation system is identified.', N'The source explicitly triggers recall action when the sterilisation system (an asset/system) breaks down.', N'NABH 6th Edition, IPC-07-E', N'NABH obligation id: IPC-07-E
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.
Workbook category: Event Response. Loaded as Execution because the trigger is not a People / Asset event in GRAC''s event taxonomy.', NULL, NULL, NULL, NULL, NULL, N'Implement the established recall procedure when a breakdown in the sterilisation system is identified.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-08-A', N'Execution', N'Implement occupational health and safety practices under written guidance to reduce microorganism-transmission risk among healthcare providers.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-08-A', N'NABH obligation id: IPC-08-A
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement occupational health and safety practices under written guidance to reduce microorganism-transmission risk among healthcare providers.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-08-B', N'State', N'Implement the staff immunisation policy.', N'A staff immunisation policy must remain in force.', N'NABH 6th Edition, IPC-08-B', N'NABH obligation id: IPC-08-B
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', N'occupational_health.immunisation_policy_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IPC-08-C', N'Execution', N'Apply work restrictions to healthcare providers with transmissible infections.', N'The source requires work restrictions in response to a healthcare provider having a transmissible infection (a people-related event).', N'NABH 6th Edition, IPC-08-C', N'NABH obligation id: IPC-08-C
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.
Workbook category: Event Response. Loaded as Execution because the trigger is not a People / Asset event in GRAC''s event taxonomy.', NULL, NULL, NULL, NULL, NULL, N'Apply work restrictions to healthcare providers with transmissible infections.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-08-D', N'Execution', N'Implement measures to prevent blood and body-fluid exposure.', N'Operational action or implementation requirement; extracted as an execution obligation.', N'NABH 6th Edition, IPC-08-D', N'NABH obligation id: IPC-08-D
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.', NULL, NULL, NULL, NULL, NULL, N'Implement measures to prevent blood and body-fluid exposure.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'IPC-08-E', N'Execution', N'Provide appropriate post-exposure prophylaxis to all concerned staff members.', N'The source requires post-exposure prophylaxis in response to a staff exposure event.', N'NABH 6th Edition, IPC-08-E', N'NABH obligation id: IPC-08-E
Review status: Draft – SME validation required
Reviewer notes: Operational interpretation; validate applicability, process owner, evidence and trigger with hospital IPC/clinical SMEs.
Workbook category: Event Response. Loaded as Execution because the trigger is not a People / Asset event in GRAC''s event taxonomy.', NULL, NULL, NULL, NULL, NULL, N'Provide appropriate post-exposure prophylaxis to all concerned staff members.', N'On an ongoing basis / when the relevant activity or trigger occurs', NULL, NULL),
  (N'PSQ1-A', N'State', N'Maintain a multidisciplinary safety committee responsible for developing, implementing and maintaining the patient safety programme.', N'The source requires an ongoing committee arrangement.', N'NABH 6th Edition, PSQ1-A', N'NABH obligation id: PSQ1-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'patient_safety.committee_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ1-B', N'Execution', N'Ensure the patient safety programme covers the major elements related to patient safety.', N'The organisation must establish and maintain comprehensive programme coverage; no specific checklist or threshold is supplied.', N'NABH 6th Edition, PSQ1-B', N'NABH obligation id: PSQ1-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure the patient safety programme covers the major elements related to patient safety.', N'Programme design and review', NULL, NULL),
  (N'PSQ1-C', N'Execution', N'Include incidents from no-harm events through sentinel events within the patient safety programme.', N'The programme scope must include the stated incident range.', N'NABH 6th Edition, PSQ1-C', N'NABH obligation id: PSQ1-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include incidents from no-harm events through sentinel events within the patient safety programme.', N'Incident severity coverage', NULL, NULL),
  (N'PSQ1-D', N'State', N'Designate patient safety officer(s) to coordinate implementation of the patient safety programme.', N'A designated coordination role is required to remain in place.', N'NABH 6th Edition, PSQ1-D', N'NABH obligation id: PSQ1-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'patient_safety.officer_designation', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ1-E', N'Execution', N'Perform proactive analysis of patient safety risks and make improvements based on the analysis.', N'The source requires analysis followed by improvement action.', N'NABH 6th Edition, PSQ1-E', N'NABH obligation id: PSQ1-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform proactive analysis of patient safety risks and make improvements based on the analysis.', N'Proactive risk analysis', NULL, NULL),
  (N'PSQ1-F', N'Execution', N'Review and update the patient safety programme at least once a year.', N'An explicit annual activity; do not convert to an invented date attribute.', N'NABH 6th Edition, PSQ1-F', N'NABH obligation id: PSQ1-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Review and update the patient safety programme at least once a year.', N'Annual programme review', NULL, NULL),
  (N'PSQ1-G', N'Execution', N'Adapt and implement applicable national or international patient-safety goals, solutions or frameworks.', N'The source requires adaptation and implementation.', N'NABH 6th Edition, PSQ1-G', N'NABH obligation id: PSQ1-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Adapt and implement applicable national or international patient-safety goals, solutions or frameworks.', N'Patient safety goals and frameworks', NULL, NULL),
  (N'PSQ2-A', N'State', N'Maintain a multidisciplinary committee responsible for developing, implementing and maintaining the quality improvement programme.', N'The source requires an ongoing committee arrangement.', N'NABH 6th Edition, PSQ2-A', N'NABH obligation id: PSQ2-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'quality_improvement.committee_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ2-B', N'Execution', N'Ensure the quality improvement programme covers the major elements related to quality assurance.', N'The source requires comprehensive programme coverage.', N'NABH 6th Edition, PSQ2-B', N'NABH obligation id: PSQ2-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure the quality improvement programme covers the major elements related to quality assurance.', N'Programme design and coverage', NULL, NULL),
  (N'PSQ2-C', N'Execution', N'Implement quality improvement activities that improve process efficiency and effectiveness.', N'The source describes an improvement outcome, not a specified measurable threshold.', N'NABH 6th Edition, PSQ2-C', N'NABH obligation id: PSQ2-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement quality improvement activities that improve process efficiency and effectiveness.', N'Process improvement', NULL, NULL),
  (N'PSQ2-D', N'Execution', N'Focus the quality improvement programme on the appropriateness of clinical care.', N'The programme must address appropriateness of clinical care.', N'NABH 6th Edition, PSQ2-D', N'NABH obligation id: PSQ2-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Focus the quality improvement programme on the appropriateness of clinical care.', N'Clinical appropriateness improvement', NULL, NULL),
  (N'PSQ2-E', N'State', N'Designate an individual to coordinate and implement the quality improvement programme.', N'A designated coordination role is required.', N'NABH 6th Edition, PSQ2-E', N'NABH obligation id: PSQ2-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'quality_improvement.coordinator_designation', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ2-F', N'Execution', N'Identify opportunities for improvement through reviews conducted at predefined intervals.', N'The source requires reviews at predefined intervals but does not state a numeric interval.', N'NABH 6th Edition, PSQ2-F', N'NABH obligation id: PSQ2-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify opportunities for improvement through reviews conducted at predefined intervals.', N'Periodic opportunity identification', NULL, NULL),
  (N'PSQ2-G', N'Execution', N'Review and update the quality improvement programme at least once a year.', N'Explicit annual review requirement.', N'NABH 6th Edition, PSQ2-G', N'NABH obligation id: PSQ2-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Review and update the quality improvement programme at least once a year.', N'Annual programme review', NULL, NULL),
  (N'PSQ2-H', N'Execution', N'Conduct audits at regular intervals as a means of continuous monitoring.', N'The source requires regular audits but does not prescribe a numeric frequency.', N'NABH 6th Edition, PSQ2-H', N'NABH obligation id: PSQ2-H
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Conduct audits at regular intervals as a means of continuous monitoring.', N'Continuous monitoring audits', NULL, NULL),
  (N'PSQ2-I', N'State', N'Establish and operate a process to monitor and improve the quality of nursing care.', N'An ongoing organisational process is required.', N'NABH 6th Edition, PSQ2-I', N'NABH obligation id: PSQ2-I
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'nursing_quality.monitoring_process_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ3-A', N'Execution', N'Identify and monitor key indicators for clinical structures, processes and outcomes.', N'Identification and monitoring are activities; no indicator values are prescribed.', N'NABH 6th Edition, PSQ3-A', N'NABH obligation id: PSQ3-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and monitor key indicators for clinical structures, processes and outcomes.', N'Clinical quality indicators', NULL, NULL),
  (N'PSQ3-B', N'Execution', N'Identify and monitor key indicators for infection prevention and control activities.', N'Identification and monitoring are activities.', N'NABH 6th Edition, PSQ3-B', N'NABH obligation id: PSQ3-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and monitor key indicators for infection prevention and control activities.', N'IPC indicators', NULL, NULL),
  (N'PSQ3-C', N'Execution', N'Identify and monitor key indicators for managerial structures, processes and outcomes.', N'Identification and monitoring are activities.', N'NABH 6th Edition, PSQ3-C', N'NABH obligation id: PSQ3-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and monitor key indicators for managerial structures, processes and outcomes.', N'Managerial quality indicators', NULL, NULL),
  (N'PSQ3-D', N'Execution', N'Identify and monitor key indicators for patient safety activities.', N'Identification and monitoring are activities.', N'NABH 6th Edition, PSQ3-D', N'NABH obligation id: PSQ3-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and monitor key indicators for patient safety activities.', N'Patient safety indicators', NULL, NULL),
  (N'PSQ3-E', N'Execution', N'Have the quality team regularly verify the data used for quality monitoring.', N'The source specifies regular verification but no numeric frequency.', N'NABH 6th Edition, PSQ3-E', N'NABH obligation id: PSQ3-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Have the quality team regularly verify the data used for quality monitoring.', N'Quality data verification', NULL, NULL),
  (N'PSQ3-F', N'Execution', N'Analyse data through a mechanism that identifies opportunities for improvement.', N'The source requires analysis and opportunity identification.', N'NABH 6th Edition, PSQ3-F', N'NABH obligation id: PSQ3-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Analyse data through a mechanism that identifies opportunities for improvement.', N'Quality data analysis', NULL, NULL),
  (N'PSQ3-G', N'Execution', N'Implement improvements and evaluate their results.', N'The source requires implementation and evaluation.', N'NABH 6th Edition, PSQ3-G', N'NABH obligation id: PSQ3-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement improvements and evaluate their results.', N'Improvement implementation and evaluation', NULL, NULL),
  (N'PSQ3-H', N'Execution', N'Communicate feedback about care and service to staff.', N'The source requires communication to staff.', N'NABH 6th Edition, PSQ3-H', N'NABH obligation id: PSQ3-H
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Communicate feedback about care and service to staff.', N'Communication of quality feedback', NULL, NULL),
  (N'PSQ4-A', N'Execution', N'Undertake quality improvement projects.', N'The source requires projects to be undertaken.', N'NABH 6th Edition, PSQ4-A', N'NABH obligation id: PSQ4-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Undertake quality improvement projects.', N'Quality improvement projects', NULL, NULL),
  (N'PSQ4-B', N'Execution', N'Include in quality improvement projects improvements to patient care delivery and hospital operations that affect cost and efficiency.', N'The source defines the scope and intended impact of projects.', N'NABH 6th Edition, PSQ4-B', N'NABH obligation id: PSQ4-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include in quality improvement projects improvements to patient care delivery and hospital operations that affect cost and efficiency.', N'Care delivery and operational improvement', NULL, NULL),
  (N'PSQ4-C', N'Execution', N'Use appropriate analytical, managerial and statistical tools for quality improvement activities.', N'The source requires appropriate tools to be used.', N'NABH 6th Edition, PSQ4-C', N'NABH obligation id: PSQ4-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use appropriate analytical, managerial and statistical tools for quality improvement activities.', N'Quality improvement tools', NULL, NULL),
  (N'PSQ4-D', N'State', N'Operate a mechanism to capture patient-reported outcome measures.', N'The source requires an established capture mechanism.', N'NABH 6th Edition, PSQ4-D', N'NABH obligation id: PSQ4-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'patient_outcomes.capture_mechanism_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ5-A', N'Execution', N'Perform clinical audits to improve the quality of patient care.', N'The source requires clinical audits for care improvement.', N'NABH 6th Edition, PSQ5-A', N'NABH obligation id: PSQ5-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Perform clinical audits to improve the quality of patient care.', N'Clinical audit execution', NULL, NULL),
  (N'PSQ5-B', N'Execution', N'Define the parameters to be audited.', N'The organisation must define audit parameters.', N'NABH 6th Edition, PSQ5-B', N'NABH obligation id: PSQ5-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Define the parameters to be audited.', N'Clinical audit planning', NULL, NULL),
  (N'PSQ5-C', N'Execution', N'Ensure medical and nursing staff participate in clinical audits.', N'The source requires participation by both staff groups.', N'NABH 6th Edition, PSQ5-C', N'NABH obligation id: PSQ5-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure medical and nursing staff participate in clinical audits.', N'Clinical audit participation', NULL, NULL),
  (N'PSQ5-D', N'Execution', N'Maintain anonymity of patients and staff in clinical audits.', N'The requirement is to maintain anonymity during audit activity.', N'NABH 6th Edition, PSQ5-D', N'NABH obligation id: PSQ5-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Maintain anonymity of patients and staff in clinical audits.', N'Clinical audit confidentiality', NULL, NULL),
  (N'PSQ5-E', N'Execution', N'Document clinical audits.', N'The source explicitly requires documentation.', N'NABH 6th Edition, PSQ5-E', N'NABH obligation id: PSQ5-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document clinical audits.', N'Clinical audit documentation', NULL, NULL),
  (N'PSQ5-F', N'Execution', N'Implement remedial measures arising from clinical audits.', N'The source requires remedial measures to be implemented.', N'NABH 6th Edition, PSQ5-F', N'NABH obligation id: PSQ5-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement remedial measures arising from clinical audits.', N'Clinical audit remedial action', NULL, NULL),
  (N'PSQ6-A', N'Execution', N'Create a culture of safety within the organisation.', N'The source describes management action to create a safety culture.', N'NABH 6th Edition, PSQ6-A', N'NABH obligation id: PSQ6-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Create a culture of safety within the organisation.', N'Safety culture leadership', NULL, NULL),
  (N'PSQ6-B', N'Execution', N'Ensure leaders at all organisational levels understand the intent of the patient safety and quality improvement programme and its implementation approach.', N'The source requires awareness across leadership levels.', N'NABH 6th Edition, PSQ6-B', N'NABH obligation id: PSQ6-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure leaders at all organisational levels understand the intent of the patient safety and quality improvement programme and its implementation approach.', N'Leadership awareness', NULL, NULL),
  (N'PSQ6-C', N'Execution', N'Involve departmental leaders in patient safety and quality improvement.', N'The source requires active involvement.', N'NABH 6th Edition, PSQ6-C', N'NABH obligation id: PSQ6-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Involve departmental leaders in patient safety and quality improvement.', N'Departmental leadership involvement', NULL, NULL),
  (N'PSQ6-D', N'Execution', N'Earmark adequate funds in the annual budget for the patient safety and quality improvement programme.', N'The source requires budget allocation but does not specify an amount.', N'NABH 6th Edition, PSQ6-D', N'NABH obligation id: PSQ6-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Earmark adequate funds in the annual budget for the patient safety and quality improvement programme.', N'Programme budgeting', NULL, NULL),
  (N'PSQ6-E', N'Execution', N'Identify organisational performance improvement targets.', N'The source requires management to identify targets; it does not prescribe target values.', N'NABH 6th Edition, PSQ6-E', N'NABH obligation id: PSQ6-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify organisational performance improvement targets.', N'Performance target setting', NULL, NULL),
  (N'PSQ6-F', N'Execution', N'Use workforce feedback to improve the patient safety and quality improvement programme.', N'The source requires management to use feedback for programme improvement.', N'NABH 6th Edition, PSQ6-F', N'NABH obligation id: PSQ6-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use workforce feedback to improve the patient safety and quality improvement programme.', N'Workforce feedback utilisation', NULL, NULL),
  (N'PSQ7-A', N'State', N'Implement an incident management system.', N'The source requires an established organisational system.', N'NABH 6th Edition, PSQ7-A', N'NABH obligation id: PSQ7-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'incident_management.system_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ7-B', N'State', N'Establish a mechanism to identify sentinel events.', N'The source requires an ongoing identification mechanism.', N'NABH 6th Edition, PSQ7-B', N'NABH obligation id: PSQ7-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'incident_management.sentinel_event_identification_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ7-C', N'State', N'Establish processes for analysis of incidents.', N'The source requires ongoing incident-analysis processes.', N'NABH 6th Edition, PSQ7-C', N'NABH obligation id: PSQ7-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', N'incident_management.analysis_process_exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'PSQ7-D', N'Execution', N'Take corrective and preventive actions based on incident analysis findings.', N'The source requires actions based on analysis findings.', N'NABH 6th Edition, PSQ7-D', N'NABH obligation id: PSQ7-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Take corrective and preventive actions based on incident analysis findings.', N'Incident corrective and preventive action', NULL, NULL),
  (N'PSQ7-E', N'Execution', N'Incorporate risks identified through incident analysis into the risk management system.', N'The source requires integration of identified risks.', N'NABH 6th Edition, PSQ7-E', N'NABH obligation id: PSQ7-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Incorporate risks identified through incident analysis into the risk management system.', N'Incident-risk integration', NULL, NULL),
  (N'PSQ7-F', N'Execution', N'Inform relevant stakeholders in cases of near miss, adverse event or sentinel event through an established process.', N'The source requires a communication process; it does not specify an external People/Asset event trigger as defined for GRAC Event Response.', N'NABH 6th Edition, PSQ7-F', N'NABH obligation id: PSQ7-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Inform relevant stakeholders in cases of near miss, adverse event or sentinel event through an established process.', N'Incident stakeholder communication', NULL, NULL),
  (N'ROM1-A', N'State', N'Maintain documented identification of the governing body and its roles and responsibilities.', N'The source requires defined and documented governance roles.', N'NABH 6th Edition, ROM1-A', N'NABH obligation id: ROM1-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', N'governance.roles_and_responsibilities_documented', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL);
INSERT #obl(code, type_code, name, obl_text, keywords, remarks, attribute, operator, state_value, unit, tolerance, action, trigger_condition, prohibited, scope) VALUES
  (N'ROM1-B', N'Execution', N'Establish and approve the organisation’s vision, mission and values.', N'The source requires those responsible for governance to lay down vision, mission and values.', N'NABH 6th Edition, ROM1-B', N'NABH obligation id: ROM1-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Establish and approve the organisation’s vision, mission and values.', N'Governance approval and communication of the organisation’s direction.', NULL, NULL),
  (N'ROM1-C', N'Execution', N'Approve documented strategic plans, operational plans and the annual budget.', N'The source explicitly requires approval of documented plans and annual budget.', N'NABH 6th Edition, ROM1-C', N'NABH obligation id: ROM1-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Approve documented strategic plans, operational plans and the annual budget.', N'Formal governance approval of plans and budget.', NULL, NULL),
  (N'ROM1-D', N'Execution', N'Monitor and measure organisational performance against the stated mission.', N'The source requires monitoring and measurement against mission.', N'NABH 6th Edition, ROM1-D', N'NABH obligation id: ROM1-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Monitor and measure organisational performance against the stated mission.', N'Periodic performance monitoring and measurement.', NULL, NULL),
  (N'ROM1-E', N'Execution', N'Appoint the organisation’s senior leaders.', N'The source specifies appointment by those responsible for governance.', N'NABH 6th Edition, ROM1-E', N'NABH obligation id: ROM1-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Appoint the organisation’s senior leaders.', N'Governance appointment of senior leadership.', NULL, NULL),
  (N'ROM1-F', N'Execution', N'Support safety initiatives, the clinical governance framework and quality improvement plans.', N'The source requires active governance support across the three named areas.', N'NABH 6th Edition, ROM1-F', N'NABH obligation id: ROM1-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Support safety initiatives, the clinical governance framework and quality improvement plans.', N'Governance support for safety, clinical governance and quality improvement.', NULL, NULL),
  (N'ROM1-G', N'Execution', N'Develop the organisation’s clinical governance framework.', N'The source uses an action requirement: develop the framework.', N'NABH 6th Edition, ROM1-G', N'NABH obligation id: ROM1-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Develop the organisation’s clinical governance framework.', N'Clinical governance framework development.', NULL, NULL),
  (N'ROM1-H', N'Execution', N'Support the organisation’s ethical management framework.', N'The source requires support for the framework.', N'NABH 6th Edition, ROM1-H', N'NABH obligation id: ROM1-H
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Support the organisation’s ethical management framework.', N'Governance support for ethical management.', NULL, NULL),
  (N'ROM1-I', N'Execution', N'Inform the public about the quality and performance of services.', N'The source requires public information.', N'NABH 6th Edition, ROM1-I', N'NABH obligation id: ROM1-I
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Inform the public about the quality and performance of services.', N'Public communication of service quality and performance.', NULL, NULL),
  (N'ROM2-A', N'Execution', N'Establish the organisation’s ethical management framework.', N'The source requires leaders to establish the framework.', N'NABH 6th Edition, ROM2-A', N'NABH obligation id: ROM2-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Establish the organisation’s ethical management framework.', N'Establishment of the ethical management framework.', NULL, NULL),
  (N'ROM2-B', N'Execution', N'Establish processes within the ethical management framework to manage ethical issues, dilemmas and concerns.', N'The source specifies processes to be included and used within the framework.', N'NABH 6th Edition, ROM2-B', N'NABH obligation id: ROM2-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Establish processes within the ethical management framework to manage ethical issues, dilemmas and concerns.', N'Operational processes for ethical issues and dilemmas.', NULL, NULL),
  (N'ROM2-C', N'Execution', N'Disclose the organisation’s ownership.', N'The source requires disclosure; it is an action rather than a continuing measurable state.', N'NABH 6th Edition, ROM2-C', N'NABH obligation id: ROM2-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Disclose the organisation’s ownership.', N'Ownership disclosure.', NULL, NULL),
  (N'ROM2-D', N'Execution', N'Represent the organisation’s affiliations and accreditations honestly.', N'The source requires truthful representation.', N'NABH 6th Edition, ROM2-D', N'NABH obligation id: ROM2-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Represent the organisation’s affiliations and accreditations honestly.', N'Accurate external representation.', NULL, NULL),
  (N'ROM3-A', N'Execution', N'Address the organisation’s sustainability programme through Environmental, Social and Governance (ESG) responsibility.', N'The source requires governance to address the ESG programme.', N'NABH 6th Edition, ROM3-A', N'NABH obligation id: ROM3-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Address the organisation’s sustainability programme through Environmental, Social and Governance (ESG) responsibility.', N'Governance oversight of the sustainability programme.', NULL, NULL),
  (N'ROM3-B', N'Execution', N'Implement initiatives towards an energy-efficient and environmentally friendly hospital.', N'The source requires the organisation to take initiatives.', N'NABH 6th Edition, ROM3-B', N'NABH obligation id: ROM3-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Implement initiatives towards an energy-efficient and environmentally friendly hospital.', N'Energy efficiency and environmental initiatives.', NULL, NULL),
  (N'ROM3-C', N'Execution', N'Address the organisation’s social responsibility.', N'The source specifies governance action on social responsibility.', N'NABH 6th Edition, ROM3-C', N'NABH obligation id: ROM3-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Address the organisation’s social responsibility.', N'Social responsibility programme and oversight.', NULL, NULL),
  (N'ROM3-D', N'Execution', N'Promote staff well-being.', N'The source states an outcome to be promoted; no threshold is prescribed.', N'NABH 6th Edition, ROM3-D', N'NABH obligation id: ROM3-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Promote staff well-being.', N'Staff well-being initiatives.', NULL, NULL),
  (N'ROM3-E', N'Execution', N'Apply sustainable procurement practices.', N'The source requires the organisation to follow practices; no specific criteria are supplied.', N'NABH 6th Edition, ROM3-E', N'NABH obligation id: ROM3-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Apply sustainable procurement practices.', N'Sustainability considerations in procurement.', NULL, NULL),
  (N'ROM3-F', N'Execution', N'Encourage employees to use common or public transportation to reduce commuting-related environmental impact and carbon footprint.', N'The source requires encouragement, not a quantified uptake target.', N'NABH 6th Edition, ROM3-F', N'NABH obligation id: ROM3-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Encourage employees to use common or public transportation to reduce commuting-related environmental impact and carbon footprint.', N'Employee encouragement and awareness measures.', NULL, NULL),
  (N'ROM3-G', N'Execution', N'Balance the financial aspects of healthcare delivery to support the hospital’s financial sustainability.', N'The source specifies balancing financial aspects without a numerical threshold.', N'NABH 6th Edition, ROM3-G', N'NABH obligation id: ROM3-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Balance the financial aspects of healthcare delivery to support the hospital’s financial sustainability.', N'Financial sustainability management.', NULL, NULL),
  (N'ROM4-A', N'Execution', N'Ensure that the person heading the organisation has appropriate administrative qualifications and experience.', N'The source requires requisite and appropriate qualifications and experience; it does not specify a universal measurable credential.', N'NABH 6th Edition, ROM4-A', N'NABH obligation id: ROM4-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Ensure that the person heading the organisation has appropriate administrative qualifications and experience.', N'Verification of qualifications and experience for the organisation head.', NULL, NULL),
  (N'ROM4-B', N'Execution', N'Ensure the organisation’s leader complies with applicable legislation, regulations and notifications.', N'The source explicitly requires compliance; no specific list is embedded in the objective element.', N'NABH 6th Edition, ROM4-B', N'NABH obligation id: ROM4-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Ensure the organisation’s leader complies with applicable legislation, regulations and notifications.', N'Leadership accountability for legal and regulatory compliance.', NULL, NULL),
  (N'ROM4-C', N'Execution', N'Appoint or participate in recruiting department leaders who support day-to-day organisational functioning.', N'The source describes a leadership action.', N'NABH 6th Edition, ROM4-C', N'NABH obligation id: ROM4-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Appoint or participate in recruiting department leaders who support day-to-day organisational functioning.', N'Recruitment and appointment of department leaders.', NULL, NULL),
  (N'ROM4-D', N'Execution', N'Ensure effective leadership for every organisational programme, service, site and department.', N'The source requires effective leadership across the listed areas.', N'NABH 6th Edition, ROM4-D', N'NABH obligation id: ROM4-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Ensure effective leadership for every organisational programme, service, site and department.', N'Leadership coverage across organisational units.', NULL, NULL),
  (N'ROM4-E', N'Execution', N'Review the organisation leader’s performance for effectiveness.', N'The source requires a review process.', N'NABH 6th Edition, ROM4-E', N'NABH obligation id: ROM4-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Review the organisation leader’s performance for effectiveness.', N'Leadership performance review.', NULL, NULL),
  (N'ROM5-A', N'Execution', N'Develop strategic and operational plans with long- and short-term goals aligned to the organisation’s vision, mission and values, in consultation with stakeholders.', N'The source specifies plans, goal horizons, alignment and consultation.', N'NABH 6th Edition, ROM5-A', N'NABH obligation id: ROM5-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Develop strategic and operational plans with long- and short-term goals aligned to the organisation’s vision, mission and values, in consultation with stakeholders.', N'Planning and stakeholder consultation.', NULL, NULL),
  (N'ROM5-B', N'Execution', N'Coordinate functioning with departments and external agencies and monitor progress towards defined goals and objectives.', N'The source explicitly requires coordination and monitoring.', N'NABH 6th Edition, ROM5-B', N'NABH obligation id: ROM5-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Coordinate functioning with departments and external agencies and monitor progress towards defined goals and objectives.', N'Cross-functional and external coordination with progress monitoring.', NULL, NULL),
  (N'ROM5-C', N'Execution', N'Plan and budget organisational activities annually.', N'The source requires an annual activity-planning and budgeting process.', N'NABH 6th Edition, ROM5-C', N'NABH obligation id: ROM5-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Plan and budget organisational activities annually.', N'Annual planning and budgeting cycle.', NULL, NULL),
  (N'ROM5-D', N'Execution', N'Review the effectiveness of committee functioning.', N'The source requires review of committee functioning.', N'NABH 6th Edition, ROM5-D', N'NABH obligation id: ROM5-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Review the effectiveness of committee functioning.', N'Committee effectiveness review.', NULL, NULL),
  (N'ROM5-E', N'Execution', N'Document measurable service standards and monitor performance against them.', N'The source requires measurable standards to be documented and monitored.', N'NABH 6th Edition, ROM5-E', N'NABH obligation id: ROM5-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Document measurable service standards and monitor performance against them.', N'Service standard definition, documentation and monitoring.', NULL, NULL),
  (N'ROM5-F', N'State', N'Maintain systems and processes for change management.', N'The source requires systems and processes to be in place; the proposed attribute is an operational representation.', N'NABH 6th Edition, ROM5-F', N'NABH obligation id: ROM5-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', N'change_management.system_and_process.exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'ROM6-A', N'Execution', N'Implement proactive risk management across the organisation.', N'The source requires leadership to ensure proactive risk management.', N'NABH 6th Edition, ROM6-A', N'NABH obligation id: ROM6-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Implement proactive risk management across the organisation.', N'Organisation-wide proactive risk management.', NULL, NULL),
  (N'ROM6-B', N'Execution', N'Provide resources for proactive risk-assessment and risk-reduction activities.', N'The source specifies provision of resources, without a quantified minimum.', N'NABH 6th Edition, ROM6-B', N'NABH obligation id: ROM6-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Provide resources for proactive risk-assessment and risk-reduction activities.', N'Resourcing risk activities.', NULL, NULL),
  (N'ROM6-C', N'Execution', N'Integrate quality improvement, risk management and strategic planning within the organisation.', N'The source requires integration, not a separately measurable static threshold.', N'NABH 6th Edition, ROM6-C', N'NABH obligation id: ROM6-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Integrate quality improvement, risk management and strategic planning within the organisation.', N'Integration of three management disciplines.', NULL, NULL),
  (N'ROM6-D', N'Execution', N'Implement systems for internal and external reporting of system and process failures.', N'The source requires implementation of reporting systems.', N'NABH 6th Edition, ROM6-D', N'NABH obligation id: ROM6-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Implement systems for internal and external reporting of system and process failures.', N'Internal and external reporting arrangements.', NULL, NULL),
  (N'ROM6-E', N'State', N'Maintain documented agreements for all outsourced services, including service parameters.', N'The source requires a documented agreement for all outsourced services; the proposed attribute is an operational representation.', N'NABH 6th Edition, ROM6-E', N'NABH obligation id: ROM6-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', N'outsourced_services.documented_agreement_with_service_parameters', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'ROM6-F', N'Execution', N'Monitor the quality of outsourced services and make improvements as required.', N'The source requires monitoring and responsive improvement.', N'NABH 6th Edition, ROM6-F', N'NABH obligation id: ROM6-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element. Draft GRAC interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Monitor the quality of outsourced services and make improvements as required.', N'Outsourced service quality monitoring and improvement.', NULL, NULL),
  (N'FMS1-A', N'Execution', N'Maintain patient safety devices and infrastructure across the organisation and inspect them periodically.', N'The source requires installation and periodic inspection; these are activities rather than a pure state.', N'NABH 6th Edition, FMS1-A', N'NABH obligation id: FMS1-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain patient safety devices and infrastructure across the organisation and inspect them periodically.', N'Installation and periodic inspection of safety devices and infrastructure.', NULL, NULL),
  (N'FMS1-B', N'Execution', N'Provide facilities for people with disabilities.', N'The source requires provision of facilities; no specific design standard or threshold is stated in this element.', N'NABH 6th Edition, FMS1-B', N'NABH obligation id: FMS1-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Provide facilities for people with disabilities.', N'Provision of accessible facilities.', NULL, NULL),
  (N'FMS1-C', N'Execution', N'Conduct facility safety inspection rounds at least once every month.', N'The source specifies a recurring activity and explicit minimum frequency.', N'NABH 6th Edition, FMS1-C', N'NABH obligation id: FMS1-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Conduct facility safety inspection rounds at least once every month.', N'Monthly facility inspection rounds.', NULL, NULL),
  (N'FMS1-D', N'Execution', N'Document facility-round inspection reports and undertake corrective and preventive measures.', N'The source combines reporting and corrective/preventive action; retained as one obligation for the intact source element.', N'NABH 6th Edition, FMS1-D', N'NABH obligation id: FMS1-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Document facility-round inspection reports and undertake corrective and preventive measures.', N'Documentation and follow-up of inspection findings.', NULL, NULL),
  (N'FMS1-E', N'Execution', N'Carry out risk assessment before construction, renovation or expansion of the existing hospital.', N'The source requires an action before specified facility changes.', N'NABH 6th Edition, FMS1-E', N'NABH obligation id: FMS1-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Carry out risk assessment before construction, renovation or expansion of the existing hospital.', N'Pre-project risk assessment.', NULL, NULL),
  (N'FMS2-A', N'Execution', N'Ensure facilities and space provisions are appropriate to the scope of services.', N'The source requires planning/appropriateness; no universal area threshold is prescribed.', N'NABH 6th Edition, FMS2-A', N'NABH obligation id: FMS2-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Ensure facilities and space provisions are appropriate to the scope of services.', N'Facility and space planning against service scope.', NULL, NULL),
  (N'FMS2-B', N'State', N'Maintain as-built and updated drawings in accordance with statutory requirements.', N'The source requires drawings to be maintained; proposed attribute is a GRAC operational representation.', N'NABH 6th Edition, FMS2-B', N'NABH obligation id: FMS2-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', N'facility.as_built_and_updated_drawings.exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'FMS2-C', N'Execution', N'Provide internal and external signage that patients, families and the community can understand.', N'The source requires signage in an understandable manner.', N'NABH 6th Edition, FMS2-C', N'NABH obligation id: FMS2-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Provide internal and external signage that patients, families and the community can understand.', N'Design, placement and review of internal and external signage.', NULL, NULL),
  (N'FMS2-D', N'State', N'Maintain round-the-clock availability of potable water and electricity.', N'The source states continuous availability; proposed attributes represent separate utility conditions.', N'NABH 6th Edition, FMS2-D', N'NABH obligation id: FMS2-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', N'utilities.potable_water.available', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'FMS2-E', N'State', N'Provide alternate electricity and water sources to serve as backup during failure or shortage.', N'The source requires backup sources; proposed attribute is an operational representation.', N'NABH 6th Edition, FMS2-E', N'NABH obligation id: FMS2-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', N'utilities.backup_sources.available', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'FMS2-F', N'Execution', N'Test the functioning of alternate electricity and water sources at a predefined frequency.', N'The source requires periodic testing but does not prescribe a universal interval.', N'NABH 6th Edition, FMS2-F', N'NABH obligation id: FMS2-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Test the functioning of alternate electricity and water sources at a predefined frequency.', N'Scheduled testing of backup sources.', NULL, NULL),
  (N'FMS3-A', N'Execution', N'Identify areas requiring additional security and define access arrangements for staff, patients and visitors through operational planning.', N'The source requires identification and planning, with documentation marker retained.', N'NABH 6th Edition, FMS3-A', N'NABH obligation id: FMS3-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Identify areas requiring additional security and define access arrangements for staff, patients and visitors through operational planning.', N'Security zoning and access planning.', NULL, NULL),
  (N'FMS3-B', N'Execution', N'Consider patient safety and structural safety, particularly in critical areas, during new-hospital planning/design/construction and existing-hospital replanning, assessment and retrofitting.', N'The source describes required consideration at planning and modification stages.', N'NABH 6th Edition, FMS3-B', N'NABH obligation id: FMS3-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Consider patient safety and structural safety, particularly in critical areas, during new-hospital planning/design/construction and existing-hospital replanning, assessment and retrofitting.', N'Structural safety considerations in facility lifecycle planning.', NULL, NULL),
  (N'FMS3-C', N'Execution', N'Conduct electrical safety audits for the facility.', N'The source requires the organisation to conduct audits.', N'NABH 6th Edition, FMS3-C', N'NABH obligation id: FMS3-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Conduct electrical safety audits for the facility.', N'Facility electrical safety audits.', NULL, NULL),
  (N'FMS3-D', N'Execution', N'Establish and use a procedure for identifying and disposing of materials that are no longer in use.', N'The source requires a procedure addressing both identification and disposal.', N'NABH 6th Edition, FMS3-D', N'NABH obligation id: FMS3-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Establish and use a procedure for identifying and disposing of materials that are no longer in use.', N'Identification and disposal procedure.', NULL, NULL),
  (N'FMS3-E', N'Execution', N'Identify hazardous materials and ensure their safe use within the organisation.', N'The source requires identification and safe use; no invented storage/handling thresholds.', N'NABH 6th Edition, FMS3-E', N'NABH obligation id: FMS3-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Identify hazardous materials and ensure their safe use within the organisation.', N'Hazardous material identification and safe-use controls.', NULL, NULL),
  (N'FMS3-F', N'Execution', N'Implement the plan for managing spills of hazardous materials when a spill occurs.', N'The source explicitly describes a spill-management plan; the triggering spill event activates the response.', N'NABH 6th Edition, FMS3-F', N'NABH obligation id: FMS3-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.
Workbook category: Event Response. Loaded as Execution because the trigger is not a People / Asset event in GRAC''s event taxonomy.', NULL, NULL, NULL, NULL, NULL, N'Implement the plan for managing spills of hazardous materials when a spill occurs.', N'Response to a hazardous-material spill.', NULL, NULL),
  (N'FMS4-A', N'Execution', N'Plan utility and engineering equipment in accordance with the organisation’s services and strategic plan.', N'The source requires planning aligned to service and strategic requirements.', N'NABH 6th Edition, FMS4-A', N'NABH obligation id: FMS4-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Plan utility and engineering equipment in accordance with the organisation’s services and strategic plan.', N'Utility/engineering equipment planning.', NULL, NULL),
  (N'FMS4-B', N'State', N'Maintain an inventory of equipment and the required equipment logs.', N'The source requires an ongoing inventory/log record; proposed attribute is operational.', N'NABH 6th Edition, FMS4-B', N'NABH obligation id: FMS4-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', N'facility_equipment.inventory_and_logs.exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'FMS4-C', N'Execution', N'Implement the documented operational and preventive/breakdown maintenance plan.', N'The source requires implementation of a documented plan.', N'NABH 6th Edition, FMS4-C', N'NABH obligation id: FMS4-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Implement the documented operational and preventive/breakdown maintenance plan.', N'Implementation of documented maintenance plans.', NULL, NULL),
  (N'FMS4-D', N'Execution', N'Periodically inspect and, where applicable, calibrate utility equipment to verify proper functioning.', N'The source specifies periodic inspection and applicable calibration, without a universal interval.', N'NABH 6th Edition, FMS4-D', N'NABH obligation id: FMS4-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Periodically inspect and, where applicable, calibrate utility equipment to verify proper functioning.', N'Inspection and calibration of utility equipment.', NULL, NULL),
  (N'FMS4-E', N'Execution', N'Ensure competent personnel operate, inspect, test and maintain equipment and utility systems.', N'The source requires competent personnel; no universal qualification is specified here.', N'NABH 6th Edition, FMS4-E', N'NABH obligation id: FMS4-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Ensure competent personnel operate, inspect, test and maintain equipment and utility systems.', N'Competence of personnel performing utility and equipment functions.', NULL, NULL),
  (N'FMS4-F', N'State', N'Ensure maintenance staff can be contacted at all times for emergency repairs.', N'The source requires 24/7 contactability; proposed attribute is operational.', N'NABH 6th Edition, FMS4-F', N'NABH obligation id: FMS4-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', N'maintenance.emergency_staff_contactable_24x7', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'FMS4-G', N'Execution', N'On critical equipment breakdown, monitor downtime from reporting through inspection and implementation of corrective actions.', N'The source explicitly ties monitoring to a critical equipment breakdown, an asset event.', N'NABH 6th Edition, FMS4-G', N'NABH obligation id: FMS4-G
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.
Workbook category: Event Response. Loaded as Execution because the trigger is not a People / Asset event in GRAC''s event taxonomy.', NULL, NULL, NULL, NULL, NULL, N'On critical equipment breakdown, monitor downtime from reporting through inspection and implementation of corrective actions.', N'Breakdown event monitoring and corrective action.', NULL, NULL),
  (N'FMS4-H', N'Execution', N'Maintain written guidance for equipment replacement, identification of unwanted material and disposal.', N'The source requires written guidance covering the listed subjects.', N'NABH 6th Edition, FMS4-H', N'NABH obligation id: FMS4-H
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain written guidance for equipment replacement, identification of unwanted material and disposal.', N'Written guidance for replacement and disposal.', NULL, NULL),
  (N'FMS5-A', N'Execution', N'Plan medical equipment in accordance with the organisation’s services and strategic plan.', N'The source requires planning aligned to service and strategic requirements.', N'NABH 6th Edition, FMS5-A', N'NABH obligation id: FMS5-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Plan medical equipment in accordance with the organisation’s services and strategic plan.', N'Medical equipment planning.', NULL, NULL),
  (N'FMS5-B', N'State', N'Maintain an inventory of medical equipment and the required equipment logs.', N'The source requires an ongoing inventory/log record; proposed attribute is operational.', N'NABH 6th Edition, FMS5-B', N'NABH obligation id: FMS5-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', N'medical_equipment.inventory_and_logs.exists', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'FMS5-C', N'Execution', N'Implement the documented operational and preventive/breakdown maintenance plan for medical equipment.', N'The source requires implementation of a documented plan.', N'NABH 6th Edition, FMS5-C', N'NABH obligation id: FMS5-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Implement the documented operational and preventive/breakdown maintenance plan for medical equipment.', N'Implementation of medical equipment maintenance plans.', NULL, NULL),
  (N'FMS5-D', N'Execution', N'Periodically inspect and calibrate medical equipment to verify proper functioning.', N'The source requires periodic activity; no universal interval is stated.', N'NABH 6th Edition, FMS5-D', N'NABH obligation id: FMS5-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Periodically inspect and calibrate medical equipment to verify proper functioning.', N'Inspection and calibration of medical equipment.', NULL, NULL),
  (N'FMS5-E', N'Execution', N'Ensure qualified and trained personnel operate and maintain medical equipment.', N'The source requires qualified and trained personnel; it does not specify universal credentials.', N'NABH 6th Edition, FMS5-E', N'NABH obligation id: FMS5-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Ensure qualified and trained personnel operate and maintain medical equipment.', N'Personnel qualification and training for medical equipment.', NULL, NULL),
  (N'FMS5-F', N'Execution', N'Maintain written guidance for medical equipment replacement and disposal.', N'The source requires written guidance.', N'NABH 6th Edition, FMS5-F', N'NABH obligation id: FMS5-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain written guidance for medical equipment replacement and disposal.', N'Written guidance for medical equipment replacement/disposal.', NULL, NULL),
  (N'FMS5-G', N'Execution', N'Monitor medical equipment and medical devices for adverse events and compliance with hazard notices on recalls.', N'The source requires ongoing monitoring; the wording does not define a People/Asset event-response trigger.', N'NABH 6th Edition, FMS5-G', N'NABH obligation id: FMS5-G
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Monitor medical equipment and medical devices for adverse events and compliance with hazard notices on recalls.', N'Medical device adverse-event and recall-hazard monitoring.', NULL, NULL),
  (N'FMS5-H', N'Execution', N'On critical medical equipment breakdown, monitor downtime from reporting through inspection and implementation of corrective actions.', N'The source explicitly ties monitoring to a critical medical equipment breakdown, an asset event.', N'NABH 6th Edition, FMS5-H', N'NABH obligation id: FMS5-H
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.
Workbook category: Event Response. Loaded as Execution because the trigger is not a People / Asset event in GRAC''s event taxonomy.', NULL, NULL, NULL, NULL, NULL, N'On critical medical equipment breakdown, monitor downtime from reporting through inspection and implementation of corrective actions.', N'Breakdown event monitoring and corrective action.', NULL, NULL),
  (N'FMS6-A', N'Execution', N'Maintain written guidance governing procurement, handling, storage, distribution, use and replenishment of medical gases.', N'The source requires written guidance covering the listed lifecycle activities.', N'NABH 6th Edition, FMS6-A', N'NABH obligation id: FMS6-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain written guidance governing procurement, handling, storage, distribution, use and replenishment of medical gases.', N'Medical gas lifecycle guidance.', NULL, NULL),
  (N'FMS6-B', N'Execution', N'Handle, store, distribute and use medical gases safely.', N'The source requires safe performance across listed activities.', N'NABH 6th Edition, FMS6-B', N'NABH obligation id: FMS6-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Handle, store, distribute and use medical gases safely.', N'Safe medical gas handling and use.', NULL, NULL),
  (N'FMS6-C', N'Execution', N'Maintain and implement an operational, inspection, testing and maintenance plan for piped medical gas, compressed air and vacuum installations.', N'The source requires a plan across operational, inspection, testing and maintenance activities.', N'NABH 6th Edition, FMS6-C', N'NABH obligation id: FMS6-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain and implement an operational, inspection, testing and maintenance plan for piped medical gas, compressed air and vacuum installations.', N'Medical gas/air/vacuum system maintenance plan.', NULL, NULL),
  (N'FMS6-D', N'Execution', N'When the primary medical gas, vacuum or compressed-air supply fails, activate an alternate source.', N'The source explicitly requires alternate sources in case of failure; failure is an asset/system event.', N'NABH 6th Edition, FMS6-D', N'NABH obligation id: FMS6-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.
Workbook category: Event Response. Loaded as Execution because the trigger is not a People / Asset event in GRAC''s event taxonomy.', NULL, NULL, NULL, NULL, NULL, N'When the primary medical gas, vacuum or compressed-air supply fails, activate an alternate source.', N'Activation of alternate supplies on primary supply failure.', NULL, NULL),
  (N'FMS6-E', N'Execution', N'Regularly test the functioning of alternate medical gas, vacuum and compressed-air sources.', N'The source requires regular testing but does not prescribe a specific interval.', N'NABH 6th Edition, FMS6-E', N'NABH obligation id: FMS6-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Regularly test the functioning of alternate medical gas, vacuum and compressed-air sources.', N'Scheduled testing of alternate sources.', NULL, NULL),
  (N'FMS7-A', N'Execution', N'Maintain and implement plans and provisions for early fire detection, abatement, containment and evacuation during fire emergencies.', N'The source requires plans and provisions; this is the standing preparedness requirement, not an individual event-triggered action.', N'NABH 6th Edition, FMS7-A', N'NABH obligation id: FMS7-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain and implement plans and provisions for early fire detection, abatement, containment and evacuation during fire emergencies.', N'Fire emergency preparedness and response arrangements.', NULL, NULL),
  (N'FMS7-B', N'Execution', N'Maintain and implement plans and provisions to identify and manage non-fire emergencies.', N'The source requires plans and provisions for non-fire emergencies.', N'NABH 6th Edition, FMS7-B', N'NABH obligation id: FMS7-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain and implement plans and provisions to identify and manage non-fire emergencies.', N'Non-fire emergency preparedness and management arrangements.', NULL, NULL),
  (N'FMS7-C', N'Execution', N'Document and display exit plans for fire and non-fire emergencies.', N'The source requires the plan to be documented and displayed.', N'NABH 6th Edition, FMS7-C', N'NABH obligation id: FMS7-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Document and display exit plans for fire and non-fire emergencies.', N'Emergency exit-plan documentation and display.', NULL, NULL),
  (N'FMS7-D', N'Execution', N'Conduct emergency mock drills at least twice each year.', N'The source specifies a minimum annual frequency of twice.', N'NABH 6th Edition, FMS7-D', N'NABH obligation id: FMS7-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Conduct emergency mock drills at least twice each year.', N'Emergency mock drills.', NULL, NULL),
  (N'FMS7-E', N'Execution', N'Maintain a maintenance plan for fire-related equipment and infrastructure.', N'The source requires a maintenance plan; no unsupported testing interval is added.', N'NABH 6th Edition, FMS7-E', N'NABH obligation id: FMS7-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation of NABH Objective Element; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Maintain a maintenance plan for fire-related equipment and infrastructure.', N'Maintenance planning for fire-safety equipment and infrastructure.', NULL, NULL),
  (N'HRM1-A', N'Execution', N'Human resource planning supports the organisation’s current and future ability to meet the care, treatment and service needs of the patient.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM1-A', N'NABH obligation id: HRM1-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Human resource planning supports the organisation’s current and future ability to meet the care, treatment and service needs of the patient.', NULL, NULL, NULL),
  (N'HRM1-B', N'State', N'The organisation maintains an adequate number and mix of staff to meet the care, treatment and service needs of the patient.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM1-B', N'NABH obligation id: HRM1-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.1.objective_element_b_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM1-C', N'Execution', N'The organisation has contingency plans to manage long and short-term workforce shortages, including unplanned shortages.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM1-C', N'NABH obligation id: HRM1-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The organisation has contingency plans to manage long and short-term workforce shortages, including unplanned shortages.', NULL, NULL, NULL),
  (N'HRM1-D', N'State', N'The job specification and job description are defined for each category of staff.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM1-D', N'NABH obligation id: HRM1-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.1.objective_element_d_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM1-E', N'Execution', N'The organisation performs a background check of new staff.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM1-E', N'NABH obligation id: HRM1-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The organisation performs a background check of new staff.', NULL, NULL, NULL),
  (N'HRM1-F', N'State', N'Reporting relationships are defined for each category of staff.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM1-F', N'NABH obligation id: HRM1-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.1.objective_element_f_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM1-G', N'Execution', N'Exit interviews are conducted and used as a tool to improve human resource practices.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM1-G', N'NABH obligation id: HRM1-G
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Exit interviews are conducted and used as a tool to improve human resource practices.', NULL, NULL, NULL),
  (N'HRM2-A', N'Execution', N'Written guidance governs the process of recruitment.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM2-A', N'NABH obligation id: HRM2-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Written guidance governs the process of recruitment.', NULL, NULL, NULL),
  (N'HRM2-B', N'Execution', N'A pre-employment medical examination is conducted on the staff.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM2-B', N'NABH obligation id: HRM2-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'A pre-employment medical examination is conducted on the staff.', NULL, NULL, NULL),
  (N'HRM2-C', N'Execution', N'The organisation defines and implements a code of conduct for its staff.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM2-C', N'NABH obligation id: HRM2-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The organisation defines and implements a code of conduct for its staff.', NULL, NULL, NULL),
  (N'HRM2-D', N'State', N'Administrative procedures for human resource management are documented.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM2-D', N'NABH obligation id: HRM2-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.2.objective_element_d_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM3-A', N'Execution', N'Staff are provided with induction training.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-A', N'NABH obligation id: HRM3-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are provided with induction training.', NULL, NULL, NULL),
  (N'HRM3-B', N'Execution', N'The induction training includes orientation to the organisation’s vision, mission and values.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-B', N'NABH obligation id: HRM3-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes orientation to the organisation’s vision, mission and values.', NULL, NULL, NULL),
  (N'HRM3-C', N'Execution', N'The induction training includes awareness on staff rights and responsibilities and patient rights and responsibilities.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-C', N'NABH obligation id: HRM3-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes awareness on staff rights and responsibilities and patient rights and responsibilities.', NULL, NULL, NULL),
  (N'HRM3-D', N'Execution', N'The induction training includes training on safety.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-D', N'NABH obligation id: HRM3-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes training on safety.', NULL, NULL, NULL),
  (N'HRM3-E', N'Execution', N'The induction training includes training on cardio-pulmonary resuscitation for staff.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-E', N'NABH obligation id: HRM3-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes training on cardio-pulmonary resuscitation for staff.', NULL, NULL, NULL),
  (N'HRM3-F', N'Execution', N'The induction training includes training in hospital infection prevention and control.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-F', N'NABH obligation id: HRM3-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes training in hospital infection prevention and control.', NULL, NULL, NULL),
  (N'HRM3-G', N'Execution', N'The induction training includes orientation to the service standards of the organisation.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-G', N'NABH obligation id: HRM3-G
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes orientation to the service standards of the organisation.', NULL, NULL, NULL),
  (N'HRM3-H', N'Execution', N'The induction training includes an orientation on administrative procedures.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-H', N'NABH obligation id: HRM3-H
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes an orientation on administrative procedures.', NULL, NULL, NULL),
  (N'HRM3-I', N'Execution', N'The induction training includes an orientation on relevant department / unit / service / programme’s policies and procedures.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-I', N'NABH obligation id: HRM3-I
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The induction training includes an orientation on relevant department / unit / service / programme’s policies and procedures.', NULL, NULL, NULL),
  (N'HRM3-J', N'Execution', N'Staff is trained on information systems, information security, information use and management.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM3-J', N'NABH obligation id: HRM3-J
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff is trained on information systems, information security, information use and management.', NULL, NULL, NULL),
  (N'HRM4-A', N'Execution', N'Written guidance governs training and development policy for the staff.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM4-A', N'NABH obligation id: HRM4-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Written guidance governs training and development policy for the staff.', NULL, NULL, NULL),
  (N'HRM4-B', N'State', N'The organisation maintains the training record.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM4-B', N'NABH obligation id: HRM4-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.4.objective_element_b_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM4-C', N'Execution', N'Training also occurs when job responsibilities change/new equipment is introduced.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM4-C', N'NABH obligation id: HRM4-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Training also occurs when job responsibilities change/new equipment is introduced.', NULL, NULL, NULL),
  (N'HRM4-D', N'Execution', N'Feedback mechanisms are in place for improvement of training and development programme.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM4-D', N'NABH obligation id: HRM4-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Feedback mechanisms are in place for improvement of training and development programme.', NULL, NULL, NULL),
  (N'HRM4-E', N'Execution', N'Evaluation of training effectiveness is done by the organisation.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM4-E', N'NABH obligation id: HRM4-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Evaluation of training effectiveness is done by the organisation.', NULL, NULL, NULL),
  (N'HRM4-F', N'Execution', N'The organisation supports continuing professional development and learning.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM4-F', N'NABH obligation id: HRM4-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The organisation supports continuing professional development and learning.', NULL, NULL, NULL),
  (N'HRM5-A', N'Execution', N'Staff involved in blood transfusion services are trained in the handling of blood and blood products.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM5-A', N'NABH obligation id: HRM5-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff involved in blood transfusion services are trained in the handling of blood and blood products.', NULL, NULL, NULL),
  (N'HRM5-B', N'Execution', N'Staff are trained in handling vulnerable patients.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM5-B', N'NABH obligation id: HRM5-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in handling vulnerable patients.', NULL, NULL, NULL),
  (N'HRM5-C', N'Execution', N'Staff are trained in control and restraint techniques.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM5-C', N'NABH obligation id: HRM5-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in control and restraint techniques.', NULL, NULL, NULL),
  (N'HRM5-D', N'Execution', N'Staff are trained in healthcare communication techniques.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM5-D', N'NABH obligation id: HRM5-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in healthcare communication techniques.', NULL, NULL, NULL),
  (N'HRM5-E', N'Execution', N'Staff involved in direct patient care are provided training on cardio-pulmonary resuscitation periodically.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM5-E', N'NABH obligation id: HRM5-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff involved in direct patient care are provided training on cardio-pulmonary resuscitation periodically.', NULL, NULL, NULL),
  (N'HRM5-F', N'Execution', N'Staff are provided training on infection prevention and control.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM5-F', N'NABH obligation id: HRM5-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are provided training on infection prevention and control.', NULL, NULL, NULL),
  (N'HRM6-A', N'Execution', N'Staff are trained in the organisation’s safety programme.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM6-A', N'NABH obligation id: HRM6-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in the organisation’s safety programme.', NULL, NULL, NULL),
  (N'HRM6-B', N'Execution', N'Staff are provided training in the detection, handling, minimisation and elimination of identified risks within the organisation’s environment.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM6-B', N'NABH obligation id: HRM6-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are provided training in the detection, handling, minimisation and elimination of identified risks within the organisation’s environment.', NULL, NULL, NULL),
  (N'HRM6-C', N'Execution', N'Staff members are made aware of procedures to follow in the event of an incident.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM6-C', N'NABH obligation id: HRM6-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff members are made aware of procedures to follow in the event of an incident.', NULL, NULL, NULL),
  (N'HRM6-D', N'Execution', N'Staff are trained in occupational safety aspects.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM6-D', N'NABH obligation id: HRM6-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in occupational safety aspects.', NULL, NULL, NULL),
  (N'HRM6-E', N'Execution', N'Staff are trained in the organisation’s disaster management plan.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM6-E', N'NABH obligation id: HRM6-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in the organisation’s disaster management plan.', NULL, NULL, NULL),
  (N'HRM6-F', N'Execution', N'Staff are trained in handling fire and non-fire emergencies.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM6-F', N'NABH obligation id: HRM6-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in handling fire and non-fire emergencies.', NULL, NULL, NULL),
  (N'HRM6-G', N'Execution', N'Staff are trained in the organisation’s quality improvement programme.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM6-G', N'NABH obligation id: HRM6-G
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Staff are trained in the organisation’s quality improvement programme.', NULL, NULL, NULL),
  (N'HRM7-A', N'Execution', N'Performance appraisal is done for staff within the organisation.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM7-A', N'NABH obligation id: HRM7-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Performance appraisal is done for staff within the organisation.', NULL, NULL, NULL),
  (N'HRM7-B', N'Execution', N'The staff are made aware of the system of appraisal at the time of induction.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM7-B', N'NABH obligation id: HRM7-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The staff are made aware of the system of appraisal at the time of induction.', NULL, NULL, NULL),
  (N'HRM7-C', N'Execution', N'Performance is evaluated based on the pre-determined criteria.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM7-C', N'NABH obligation id: HRM7-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Performance is evaluated based on the pre-determined criteria.', NULL, NULL, NULL),
  (N'HRM7-D', N'Execution', N'The appraisal system is used as a tool for further development.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM7-D', N'NABH obligation id: HRM7-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The appraisal system is used as a tool for further development.', NULL, NULL, NULL),
  (N'HRM7-E', N'State', N'Performance appraisal is carried out at defined intervals and is documented.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM7-E', N'NABH obligation id: HRM7-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.7.objective_element_e_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM8-A', N'Execution', N'Written guidance governs disciplinary and grievance handling mechanisms.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM8-A', N'NABH obligation id: HRM8-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Written guidance governs disciplinary and grievance handling mechanisms.', NULL, NULL, NULL),
  (N'HRM8-B', N'Execution', N'The disciplinary and grievance handling mechanism is known to all categories of staff of the organisation.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM8-B', N'NABH obligation id: HRM8-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The disciplinary and grievance handling mechanism is known to all categories of staff of the organisation.', NULL, NULL, NULL),
  (N'HRM8-C', N'Execution', N'The disciplinary policy and procedure are based on the principles of natural justice.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM8-C', N'NABH obligation id: HRM8-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The disciplinary policy and procedure are based on the principles of natural justice.', NULL, NULL, NULL),
  (N'HRM8-D', N'Execution', N'The disciplinary and grievance procedure is in consonance with the prevailing laws.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM8-D', N'NABH obligation id: HRM8-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The disciplinary and grievance procedure is in consonance with the prevailing laws.', NULL, NULL, NULL),
  (N'HRM8-E', N'Execution', N'There is a provision for appeals in all disciplinary cases.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM8-E', N'NABH obligation id: HRM8-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'There is a provision for appeals in all disciplinary cases.', NULL, NULL, NULL),
  (N'HRM8-F', N'Execution', N'Actions are taken to redress the grievance.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM8-F', N'NABH obligation id: HRM8-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Actions are taken to redress the grievance.', NULL, NULL, NULL),
  (N'HRM9-A', N'Execution', N'Health problems of the staff, including occupational health hazards, are taken care of in accordance with the organisation’s policy.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM9-A', N'NABH obligation id: HRM9-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Health problems of the staff, including occupational health hazards, are taken care of in accordance with the organisation’s policy.', NULL, NULL, NULL),
  (N'HRM9-B', N'Execution', N'Health checks of staff dealing with direct patient care are done at least once a year and the findings / results are documented.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM9-B', N'NABH obligation id: HRM9-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Health checks of staff dealing with direct patient care are done at least once a year and the findings / results are documented.', NULL, NULL, NULL),
  (N'HRM9-C', N'Execution', N'Organisation provides treatment to staff who sustain workplace-related injuries.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM9-C', N'NABH obligation id: HRM9-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Organisation provides treatment to staff who sustain workplace-related injuries.', NULL, NULL, NULL),
  (N'HRM9-D', N'Execution', N'The organisation has measures in place for prevention and handling workplace violence.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM9-D', N'NABH obligation id: HRM9-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The organisation has measures in place for prevention and handling workplace violence.', NULL, NULL, NULL),
  (N'HRM10-A', N'State', N'Personal files are maintained with respect to all staff, and their confidentiality is ensured.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM10-A', N'NABH obligation id: HRM10-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.10.objective_element_a_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM10-B', N'Execution', N'The personal files contain personal information regarding the staff’s qualification, job description, verification of credentials and health status.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM10-B', N'NABH obligation id: HRM10-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The personal files contain personal information regarding the staff’s qualification, job description, verification of credentials and health status.', NULL, NULL, NULL),
  (N'HRM10-C', N'State', N'Records of in-service training and education are maintained.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM10-C', N'NABH obligation id: HRM10-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.10.objective_element_c_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM10-D', N'State', N'Personal files contain results of all evaluations and remarks.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM10-D', N'NABH obligation id: HRM10-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.10.objective_element_d_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM11-A', N'Execution', N'Medical professionals permitted by law, regulation and the organisation provide patient care without supervision are identified.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM11-A', N'NABH obligation id: HRM11-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Medical professionals permitted by law, regulation and the organisation provide patient care without supervision are identified.', NULL, NULL, NULL),
  (N'HRM11-B', N'State', N'The education, registration, training and experience of the identified medical professionals are documented and updated periodically.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM11-B', N'NABH obligation id: HRM11-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.11.objective_element_b_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM11-C', N'Execution', N'The information about medical professionals is appropriately verified when possible.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM11-C', N'NABH obligation id: HRM11-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The information about medical professionals is appropriately verified when possible.', NULL, NULL, NULL),
  (N'HRM11-D', N'Execution', N'Medical professionals are granted privileges to admit and care for patients in consonance with their qualification, training, experience and registration.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM11-D', N'NABH obligation id: HRM11-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Medical professionals are granted privileges to admit and care for patients in consonance with their qualification, training, experience and registration.', NULL, NULL, NULL),
  (N'HRM11-E', N'Execution', N'The requisite services to be provided by the medical professionals are known to them as well as the various departments / units of the organisation.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM11-E', N'NABH obligation id: HRM11-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The requisite services to be provided by the medical professionals are known to them as well as the various departments / units of the organisation.', NULL, NULL, NULL),
  (N'HRM11-F', N'Execution', N'Medical professionals admit and care for patients as per their privileging.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM11-F', N'NABH obligation id: HRM11-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Medical professionals admit and care for patients as per their privileging.', NULL, NULL, NULL),
  (N'HRM12-A', N'Execution', N'Nursing staff permitted by law, regulation and the organisation to provide patient care without supervision are identified.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM12-A', N'NABH obligation id: HRM12-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Nursing staff permitted by law, regulation and the organisation to provide patient care without supervision are identified.', NULL, NULL, NULL),
  (N'HRM12-B', N'State', N'The education, registration, training and experience of nursing staff are documented and updated periodically.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM12-B', N'NABH obligation id: HRM12-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.12.objective_element_b_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM12-C', N'Execution', N'The information about the nursing staff is appropriately verified when possible.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM12-C', N'NABH obligation id: HRM12-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The information about the nursing staff is appropriately verified when possible.', NULL, NULL, NULL),
  (N'HRM12-D', N'Execution', N'Nursing staff are granted privileges in consonance with their qualification, training, experience and registration.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM12-D', N'NABH obligation id: HRM12-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Nursing staff are granted privileges in consonance with their qualification, training, experience and registration.', NULL, NULL, NULL),
  (N'HRM12-E', N'Execution', N'The requisite services to be provided by the nursing staff are known to them as well as the concerned departments / units of the organisation.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM12-E', N'NABH obligation id: HRM12-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The requisite services to be provided by the nursing staff are known to them as well as the concerned departments / units of the organisation.', NULL, NULL, NULL),
  (N'HRM12-F', N'Execution', N'Nursing professionals care for patients as per their privileging.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM12-F', N'NABH obligation id: HRM12-F
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Nursing professionals care for patients as per their privileging.', NULL, NULL, NULL),
  (N'HRM13-A', N'Execution', N'Para-clinical professionals permitted by law, regulation and the organisation to provide patient care without supervision are identified.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM13-A', N'NABH obligation id: HRM13-A
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Para-clinical professionals permitted by law, regulation and the organisation to provide patient care without supervision are identified.', NULL, NULL, NULL),
  (N'HRM13-B', N'State', N'The education, registration, training and experience of para-clinical professionals are appropriately verified, documented and updated periodically.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM13-B', N'NABH obligation id: HRM13-B
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', N'hrm.13.objective_element_b_arrangement', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'HRM13-C', N'Execution', N'Para-clinical professionals are granted privileges in consonance with their qualification, training, experience and registration.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM13-C', N'NABH obligation id: HRM13-C
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Para-clinical professionals are granted privileges in consonance with their qualification, training, experience and registration.', NULL, NULL, NULL),
  (N'HRM13-D', N'Execution', N'The requisite services to be provided by the para-clinical professionals are known to them as well as the concerned departments/units of the organisation.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM13-D', N'NABH obligation id: HRM13-D
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'The requisite services to be provided by the para-clinical professionals are known to them as well as the concerned departments/units of the organisation.', NULL, NULL, NULL),
  (N'HRM13-E', N'Execution', N'Para-clinical professionals care for patients as per their privileging.', N'Draft semantic extraction from the intact NABH Objective Element; category and operational wording require hospital SME validation.', N'NABH 6th Edition, HRM13-E', N'NABH obligation id: HRM13-E
Review status: Draft – human review required
Reviewer notes: Draft interpretation; hospital SME validation required.', NULL, NULL, NULL, NULL, NULL, N'Para-clinical professionals care for patients as per their privileging.', NULL, NULL, NULL),
  (N'IMS1-A', N'Execution', N'Identify the information needs of patients, visitors, staff, management, external agencies and the community.', N'Requires an organisational activity to identify stakeholder information needs.', N'NABH 6th Edition, IMS1-A', N'NABH obligation id: IMS1-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify the information needs of patients, visitors, staff, management, external agencies and the community.', N'Stakeholder information-needs assessment', NULL, NULL),
  (N'IMS1-B', N'Execution', N'Capture and/or disseminate the identified information needs.', N'Requires information needs to be captured and/or disseminated.', N'NABH 6th Edition, IMS1-B', N'NABH obligation id: IMS1-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Capture and/or disseminate the identified information needs.', N'Capture and dissemination of identified information needs', NULL, NULL),
  (N'IMS1-C', N'Execution', N'Select information management processes and technology acquisitions commensurate with identified information needs.', N'Requires decisions and acquisitions to be aligned to identified needs.', N'NABH 6th Edition, IMS1-C', N'NABH obligation id: IMS1-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Select information management processes and technology acquisitions commensurate with identified information needs.', N'Information management and technology acquisition', NULL, NULL),
  (N'IMS1-D', N'Execution', N'Implement a maintenance plan for information technology and the communication network.', N'Requires implementation of a maintenance plan.', N'NABH 6th Edition, IMS1-D', N'NABH obligation id: IMS1-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Implement a maintenance plan for information technology and the communication network.', N'IT and communication network maintenance', NULL, NULL),
  (N'IMS1-E', N'Execution', N'Establish and implement a contingency plan that ensures continuity of information capture, integration and dissemination.', N'Requires contingency planning and implementation.', N'NABH 6th Edition, IMS1-E', N'NABH obligation id: IMS1-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Establish and implement a contingency plan that ensures continuity of information capture, integration and dissemination.', N'Information continuity contingency arrangements', NULL, NULL),
  (N'IMS1-F', N'State', N'Maintain information resources that are accurate and meet stakeholder requirements.', N'Describes an ongoing quality condition of information resources.', N'NABH 6th Edition, IMS1-F', N'NABH obligation id: IMS1-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'ims.information_resources.accurate', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS1-G', N'Execution', N'Contribute to external databases in accordance with applicable laws and regulations.', N'Requires the organisation to perform external database contributions subject to law and regulation.', N'NABH 6th Edition, IMS1-G', N'NABH obligation id: IMS1-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Contribute to external databases in accordance with applicable laws and regulations.', N'External database contribution', NULL, NULL),
  (N'IMS1-H', N'Execution', N'Make efforts to use digital health technology to improve operational efficiency, patient safety and patient experience.', N'Expressly framed as efforts to use technology; no mandatory outcome or threshold is stated.', N'NABH 6th Edition, IMS1-H', N'NABH obligation id: IMS1-H
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Make efforts to use digital health technology to improve operational efficiency, patient safety and patient experience.', N'Digital health technology adoption efforts', NULL, NULL),
  (N'IMS2-A', N'Execution', N'Standardise processes for data collection.', N'Requires processes to be established and standardised.', N'NABH 6th Edition, IMS2-A', N'NABH obligation id: IMS2-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Standardise processes for data collection.', N'Data collection process standardisation', NULL, NULL),
  (N'IMS2-B', N'Execution', N'Analyse data to meet the organisation’s information needs.', N'Requires data analysis activity.', N'NABH 6th Edition, IMS2-B', N'NABH obligation id: IMS2-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Analyse data to meet the organisation’s information needs.', N'Data analysis', NULL, NULL),
  (N'IMS2-C', N'Execution', N'Disseminate information in a timely and accurate manner.', N'Requires an information dissemination process.', N'NABH 6th Edition, IMS2-C', N'NABH obligation id: IMS2-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Disseminate information in a timely and accurate manner.', N'Information dissemination', NULL, NULL),
  (N'IMS2-D', N'Execution', N'Store and retrieve data according to the organisation’s information needs.', N'Requires data storage and retrieval activities.', N'NABH 6th Edition, IMS2-D', N'NABH obligation id: IMS2-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Store and retrieve data according to the organisation’s information needs.', N'Data storage and retrieval', NULL, NULL),
  (N'IMS2-E', N'Execution', N'Involve clinical and managerial staff in selecting, integrating and using data to meet information needs.', N'Requires participation by specified staff groups in data-related activities.', N'NABH 6th Edition, IMS2-E', N'NABH obligation id: IMS2-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Involve clinical and managerial staff in selecting, integrating and using data to meet information needs.', N'Clinical and managerial participation', NULL, NULL),
  (N'IMS3-A', N'Execution', N'Assign a unique identifier to each medical record.', N'Requires assignment of an identifier.', N'NABH 6th Edition, IMS3-A', N'NABH obligation id: IMS3-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Assign a unique identifier to each medical record.', N'Medical record identification', NULL, NULL),
  (N'IMS3-B', N'Execution', N'Identify and document the contents of the medical record.', N'Requires identification and documentation of record contents.', N'NABH 6th Edition, IMS3-B', N'NABH obligation id: IMS3-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Identify and document the contents of the medical record.', N'Medical record content definition and documentation', NULL, NULL),
  (N'IMS3-C', N'State', N'Maintain each medical record as a complete, up-to-date and chronological account of patient care.', N'Describes an ongoing condition of the medical record.', N'NABH 6th Edition, IMS3-C', N'NABH obligation id: IMS3-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'medical_record.patient_care_account_status', N'=', N'complete_up_to_date_chronological', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS3-D', N'Execution', N'Ensure that only authorised staff make entries in the medical record.', N'Requires access/authorisation controls over record entries.', N'NABH 6th Edition, IMS3-D', N'NABH obligation id: IMS3-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure that only authorised staff make entries in the medical record.', N'Authorisation of medical record entries', NULL, NULL),
  (N'IMS3-E', N'Execution', N'Ensure every medical record entry is signed, dated and timed.', N'Requires each entry to carry specified documentation elements.', N'NABH 6th Edition, IMS3-E', N'NABH obligation id: IMS3-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Ensure every medical record entry is signed, dated and timed.', N'Medical record entry authentication and timestamping', NULL, NULL),
  (N'IMS3-F', N'State', N'Maintain the ability to identify the author of every medical record entry.', N'Describes an ongoing traceability condition.', N'NABH 6th Edition, IMS3-F', N'NABH obligation id: IMS3-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'medical_record.entry_author_identifiable', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS3-G', N'State', N'Ensure medical records use only authorised abbreviations.', N'Describes a continuing condition governing abbreviations used in records.', N'NABH 6th Edition, IMS3-G', N'NABH obligation id: IMS3-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'medical_record.abbreviations_authorised_only', N'=', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS4-A', N'State', N'Ensure the medical record contains the reasons for admission, diagnosis and care plan.', N'Specifies required content that must be present in the record.', N'NABH 6th Edition, IMS4-A', N'NABH obligation id: IMS4-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'medical_record.required_admission_diagnosis_care_plan_content', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS4-B', N'State', N'Ensure the medical record contains details of assessments, re-assessments and consultations.', N'Specifies required content that must be present in the record.', N'NABH 6th Edition, IMS4-B', N'NABH obligation id: IMS4-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'medical_record.assessment_reassessment_consultation_details', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS4-C', N'State', N'Ensure the medical record contains investigation results and details of care provided.', N'Specifies required content that must be present in the record.', N'NABH 6th Edition, IMS4-C', N'NABH obligation id: IMS4-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'medical_record.investigation_and_care_details', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS4-D', N'Execution', N'Incorporate operative and other procedures performed into the medical record.', N'Requires documentation of procedures performed.', N'NABH 6th Edition, IMS4-D', N'NABH obligation id: IMS4-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Incorporate operative and other procedures performed into the medical record.', N'Procedure documentation', NULL, NULL),
  (N'IMS4-E', N'Execution', N'Record the details of transfer in the medical record when a patient is transferred to another organisation.', N'Requires transfer details to be documented when the transfer occurs; this is a patient-care event, not a People/Asset event under GRAC’s Event Response definition.', N'NABH 6th Edition, IMS4-E', N'NABH obligation id: IMS4-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Record the details of transfer in the medical record when a patient is transferred to another organisation.', N'Transfer documentation', NULL, NULL),
  (N'IMS4-F', N'State', N'Maintain a signed copy of the discharge summary in the medical record.', N'Specifies a record-content condition.', N'NABH 6th Edition, IMS4-F', N'NABH obligation id: IMS4-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'medical_record.signed_discharge_summary_present', N'exists', N'true', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS4-G', N'Execution', N'Include a copy of the medical certificate of cause of death in the medical record in case of death.', N'Requires documentation when the stated clinical circumstance occurs; not a People/Asset event.', N'NABH 6th Edition, IMS4-G', N'NABH obligation id: IMS4-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include a copy of the medical certificate of cause of death in the medical record in case of death.', N'Cause-of-death certificate documentation', NULL, NULL),
  (N'IMS4-H', N'Execution', N'Provide care providers access to current and past medical records.', N'Requires access to be provided to care providers.', N'NABH 6th Edition, IMS4-H', N'NABH obligation id: IMS4-H
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Provide care providers access to current and past medical records.', N'Care-provider medical record access', NULL, NULL),
  (N'IMS5-A', N'State', N'Maintain confidentiality of records, data and information.', N'Ongoing confidentiality condition.', N'NABH 6th Edition, IMS5-A', N'NABH obligation id: IMS5-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'information.confidentiality_status', N'=', N'maintained', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS5-B', N'State', N'Maintain integrity of records, data and information.', N'Ongoing integrity condition.', N'NABH 6th Edition, IMS5-B', N'NABH obligation id: IMS5-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'information.integrity_status', N'=', N'maintained', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS5-C', N'State', N'Maintain security of records, data and information.', N'Ongoing security condition.', N'NABH 6th Edition, IMS5-C', N'NABH obligation id: IMS5-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'information.security_status', N'=', N'maintained', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS5-D', N'Execution', N'Use developments in appropriate technology to improve confidentiality, integrity and security.', N'Requires use of appropriate technological developments.', N'NABH 6th Edition, IMS5-D', N'NABH obligation id: IMS5-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use developments in appropriate technology to improve confidentiality, integrity and security.', N'Technology-enabled security improvement', NULL, NULL),
  (N'IMS5-E', N'Execution', N'Disclose privileged health information only when authorised by the patient and/or required by law.', N'Requires controlled disclosure according to the stated authorisation/legal grounds.', N'NABH 6th Edition, IMS5-E', N'NABH obligation id: IMS5-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Disclose privileged health information only when authorised by the patient and/or required by law.', N'Authorised disclosure of privileged health information', NULL, NULL),
  (N'IMS5-F', N'Execution', N'Address requests for access to medical record information from patients, physicians and other public agencies consistently.', N'Requires consistent handling of access requests.', N'NABH 6th Edition, IMS5-F', N'NABH obligation id: IMS5-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Address requests for access to medical record information from patients, physicians and other public agencies consistently.', N'Medical record information access requests', NULL, NULL),
  (N'IMS6-A', N'Execution', N'Establish and operate an effective document-control process.', N'Requires a process to be established and operated.', N'NABH 6th Edition, IMS6-A', N'NABH obligation id: IMS6-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Establish and operate an effective document-control process.', N'Document control', NULL, NULL),
  (N'IMS6-B', N'Execution', N'Retain patients’ clinical records, data and information according to the organisation’s requirements.', N'Requires records and information to be retained according to defined requirements; no retention period is specified in the OE.', N'NABH 6th Edition, IMS6-B', N'NABH obligation id: IMS6-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Retain patients’ clinical records, data and information according to the organisation’s requirements.', N'Clinical record and information retention', NULL, NULL),
  (N'IMS6-C', N'State', N'Ensure the retention process provides the expected confidentiality and security.', N'Specifies an ongoing condition of the retention process.', N'NABH 6th Edition, IMS6-C', N'NABH obligation id: IMS6-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation. Proposed State attributes/values require hospital SME validation.', N'record_retention.confidentiality_and_security', N'=', N'maintained', NULL, NULL, NULL, NULL, NULL, NULL),
  (N'IMS6-D', N'Execution', N'Destroy medical records, data and information in accordance with written guidance.', N'Requires destruction to follow written guidance.', N'NABH 6th Edition, IMS6-D', N'NABH obligation id: IMS6-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Destroy medical records, data and information in accordance with written guidance.', N'Controlled destruction of records and information', NULL, NULL),
  (N'IMS7-A', N'Execution', N'Review medical records periodically.', N'Requires periodic review activity; the OE does not specify a fixed interval.', N'NABH 6th Edition, IMS7-A', N'NABH obligation id: IMS7-A
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Review medical records periodically.', N'Periodic medical record review', NULL, NULL),
  (N'IMS7-B', N'Execution', N'Use a representative sample based on statistical principles for medical record review.', N'Requires a statistically grounded sampling method.', N'NABH 6th Edition, IMS7-B', N'NABH obligation id: IMS7-B
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Use a representative sample based on statistical principles for medical record review.', N'Medical record review sampling', NULL, NULL),
  (N'IMS7-C', N'Execution', N'Conduct medical record reviews through identified individuals.', N'Requires review responsibility to be assigned to identified individuals.', N'NABH 6th Edition, IMS7-C', N'NABH obligation id: IMS7-C
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Conduct medical record reviews through identified individuals.', N'Medical record review responsibility', NULL, NULL),
  (N'IMS7-D', N'Execution', N'Conduct medical record reviews against identified parameters.', N'Requires defined review parameters.', N'NABH 6th Edition, IMS7-D', N'NABH obligation id: IMS7-D
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Conduct medical record reviews against identified parameters.', N'Medical record review criteria', NULL, NULL),
  (N'IMS7-E', N'Execution', N'Include records of both active and discharged patients in the review process.', N'Requires coverage of both record populations.', N'NABH 6th Edition, IMS7-E', N'NABH obligation id: IMS7-E
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Include records of both active and discharged patients in the review process.', N'Medical record review population', NULL, NULL),
  (N'IMS7-F', N'Execution', N'Document deficiencies identified during medical record review.', N'Requires findings/deficiencies to be recorded.', N'NABH 6th Edition, IMS7-F', N'NABH obligation id: IMS7-F
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Document deficiencies identified during medical record review.', N'Medical record review findings', NULL, NULL),
  (N'IMS7-G', N'Execution', N'Undertake appropriate corrective and preventive measures in response to medical record review findings.', N'Requires corrective and preventive action.', N'NABH 6th Edition, IMS7-G', N'NABH obligation id: IMS7-G
Review status: Draft – human review required
Reviewer notes: Derived from the complete NABH Objective Element; not an official NABH interpretation.', NULL, NULL, NULL, NULL, NULL, N'Undertake appropriate corrective and preventive measures in response to medical record review findings.', N'Corrective and preventive action from record review', NULL, NULL);
INSERT #som(obl_code, src_id) VALUES
  (N'AAC1-A', N'NABH6-AAC1-OE-A'),
  (N'AAC1-B1', N'NABH6-AAC1-OE-B'),
  (N'AAC1-B2', N'NABH6-AAC1-OE-B'),
  (N'AAC1-B3', N'NABH6-AAC1-OE-B'),
  (N'AAC1-B4', N'NABH6-AAC1-OE-B'),
  (N'AAC1-C', N'NABH6-AAC1-OE-C'),
  (N'AAC1-D', N'NABH6-AAC1-OE-D'),
  (N'AAC10-A', N'NABH6-AAC10-OE-A'),
  (N'AAC10-B', N'NABH6-AAC10-OE-B'),
  (N'AAC10-C', N'NABH6-AAC10-OE-C'),
  (N'AAC10-D', N'NABH6-AAC10-OE-D'),
  (N'AAC10-E', N'NABH6-AAC10-OE-E'),
  (N'AAC10-F', N'NABH6-AAC10-OE-F'),
  (N'AAC10-G-1', N'NABH6-AAC10-OE-G'),
  (N'AAC10-G-2', N'NABH6-AAC10-OE-G'),
  (N'AAC10-H', N'NABH6-AAC10-OE-H'),
  (N'AAC11-A', N'NABH6-AAC11-OE-A'),
  (N'AAC11-B', N'NABH6-AAC11-OE-B'),
  (N'AAC11-C-1', N'NABH6-AAC11-OE-C'),
  (N'AAC11-C-2', N'NABH6-AAC11-OE-C'),
  (N'AAC11-D', N'NABH6-AAC11-OE-D'),
  (N'AAC11-E', N'NABH6-AAC11-OE-E'),
  (N'AAC12-A', N'NABH6-AAC12-OE-A'),
  (N'AAC12-B', N'NABH6-AAC12-OE-B'),
  (N'AAC12-C', N'NABH6-AAC12-OE-C'),
  (N'AAC12-D', N'NABH6-AAC12-OE-D'),
  (N'AAC12-E', N'NABH6-AAC12-OE-E'),
  (N'AAC12-F', N'NABH6-AAC12-OE-F'),
  (N'AAC12-G-1', N'NABH6-AAC12-OE-G'),
  (N'AAC12-G-2', N'NABH6-AAC12-OE-G'),
  (N'AAC12-G-3', N'NABH6-AAC12-OE-G'),
  (N'AAC13-A', N'NABH6-AAC13-OE-A'),
  (N'AAC13-B', N'NABH6-AAC13-OE-B'),
  (N'AAC13-C-1', N'NABH6-AAC13-OE-C'),
  (N'AAC13-C-2', N'NABH6-AAC13-OE-C'),
  (N'AAC13-C-3', N'NABH6-AAC13-OE-C'),
  (N'AAC13-D', N'NABH6-AAC13-OE-D'),
  (N'AAC13-E', N'NABH6-AAC13-OE-E'),
  (N'AAC2-A', N'NABH6-AAC2-OE-A'),
  (N'AAC2-B', N'NABH6-AAC2-OE-B'),
  (N'AAC2-C', N'NABH6-AAC2-OE-C'),
  (N'AAC2-D', N'NABH6-AAC2-OE-D'),
  (N'AAC2-E', N'NABH6-AAC2-OE-E'),
  (N'AAC3-A', N'NABH6-AAC3-OE-A'),
  (N'AAC3-B', N'NABH6-AAC3-OE-B'),
  (N'AAC3-C', N'NABH6-AAC3-OE-C'),
  (N'AAC3-D', N'NABH6-AAC3-OE-D'),
  (N'AAC4-A', N'NABH6-AAC4-OE-A'),
  (N'AAC4-B', N'NABH6-AAC4-OE-B'),
  (N'AAC4-C', N'NABH6-AAC4-OE-C'),
  (N'AAC4-D1', N'NABH6-AAC4-OE-D'),
  (N'AAC4-D2', N'NABH6-AAC4-OE-D'),
  (N'AAC4-D3', N'NABH6-AAC4-OE-D'),
  (N'AAC4-D4', N'NABH6-AAC4-OE-D'),
  (N'AAC4-E', N'NABH6-AAC4-OE-E'),
  (N'AAC4-F', N'NABH6-AAC4-OE-F'),
  (N'AAC4-G', N'NABH6-AAC4-OE-G'),
  (N'AAC5-A1', N'NABH6-AAC5-OE-A'),
  (N'AAC5-A2', N'NABH6-AAC5-OE-A'),
  (N'AAC5-A3', N'NABH6-AAC5-OE-A'),
  (N'AAC5-B', N'NABH6-AAC5-OE-B'),
  (N'AAC5-C1', N'NABH6-AAC5-OE-C'),
  (N'AAC5-C2', N'NABH6-AAC5-OE-C'),
  (N'AAC5-D', N'NABH6-AAC5-OE-D'),
  (N'AAC5-E1', N'NABH6-AAC5-OE-E'),
  (N'AAC5-E2', N'NABH6-AAC5-OE-E'),
  (N'AAC5-E3', N'NABH6-AAC5-OE-E'),
  (N'AAC6-A', N'NABH6-AAC6-OE-A'),
  (N'AAC6-B', N'NABH6-AAC6-OE-B'),
  (N'AAC6-C', N'NABH6-AAC6-OE-C'),
  (N'AAC6-D-1', N'NABH6-AAC6-OE-D'),
  (N'AAC6-D-2', N'NABH6-AAC6-OE-D'),
  (N'AAC6-D-3', N'NABH6-AAC6-OE-D'),
  (N'AAC6-E-1', N'NABH6-AAC6-OE-E'),
  (N'AAC6-E-2', N'NABH6-AAC6-OE-E'),
  (N'AAC6-E-3', N'NABH6-AAC6-OE-E'),
  (N'AAC6-F', N'NABH6-AAC6-OE-F'),
  (N'AAC6-G', N'NABH6-AAC6-OE-G'),
  (N'AAC6-H', N'NABH6-AAC6-OE-H'),
  (N'AAC6-I', N'NABH6-AAC6-OE-I'),
  (N'AAC6-J', N'NABH6-AAC6-OE-J'),
  (N'AAC7-A', N'NABH6-AAC7-OE-A'),
  (N'AAC7-B', N'NABH6-AAC7-OE-B'),
  (N'AAC7-C', N'NABH6-AAC7-OE-C'),
  (N'AAC7-D', N'NABH6-AAC7-OE-D'),
  (N'AAC7-E', N'NABH6-AAC7-OE-E'),
  (N'AAC7-F', N'NABH6-AAC7-OE-F'),
  (N'AAC7-G', N'NABH6-AAC7-OE-G'),
  (N'AAC8-A', N'NABH6-AAC8-OE-A'),
  (N'AAC8-B', N'NABH6-AAC8-OE-B'),
  (N'AAC8-C-1', N'NABH6-AAC8-OE-C'),
  (N'AAC8-C-2', N'NABH6-AAC8-OE-C'),
  (N'AAC8-D-1', N'NABH6-AAC8-OE-D'),
  (N'AAC8-D-2', N'NABH6-AAC8-OE-D'),
  (N'AAC8-D-3', N'NABH6-AAC8-OE-D'),
  (N'AAC8-E', N'NABH6-AAC8-OE-E'),
  (N'AAC8-F', N'NABH6-AAC8-OE-F'),
  (N'AAC8-G', N'NABH6-AAC8-OE-G'),
  (N'AAC8-H', N'NABH6-AAC8-OE-H'),
  (N'AAC8-I', N'NABH6-AAC8-OE-I'),
  (N'AAC9-A', N'NABH6-AAC9-OE-A'),
  (N'AAC9-B', N'NABH6-AAC9-OE-B'),
  (N'AAC9-C', N'NABH6-AAC9-OE-C'),
  (N'AAC9-D', N'NABH6-AAC9-OE-D'),
  (N'AAC9-E', N'NABH6-AAC9-OE-E'),
  (N'AAC9-F', N'NABH6-AAC9-OE-F'),
  (N'AAC9-G', N'NABH6-AAC9-OE-G'),
  (N'AAC9-H-1', N'NABH6-AAC9-OE-H'),
  (N'AAC9-H-2', N'NABH6-AAC9-OE-H'),
  (N'AAC9-I-1', N'NABH6-AAC9-OE-I'),
  (N'AAC9-I-2', N'NABH6-AAC9-OE-I'),
  (N'AAC9-J', N'NABH6-AAC9-OE-J'),
  (N'AAC9-K', N'NABH6-AAC9-OE-K'),
  (N'COP1-A', N'NABH6-COP1-OE-A'),
  (N'COP1-B', N'NABH6-COP1-OE-B'),
  (N'COP1-C', N'NABH6-COP1-OE-C'),
  (N'COP1-D-1', N'NABH6-COP1-OE-D'),
  (N'COP1-D-2', N'NABH6-COP1-OE-D'),
  (N'COP1-D-3', N'NABH6-COP1-OE-D'),
  (N'COP1-E-1', N'NABH6-COP1-OE-E'),
  (N'COP1-E-2', N'NABH6-COP1-OE-E'),
  (N'COP1-F', N'NABH6-COP1-OE-F'),
  (N'COP10-A-B2', N'NABH6-COP10-OE-A'),
  (N'COP10-B-B2', N'NABH6-COP10-OE-B'),
  (N'COP10-C-B2', N'NABH6-COP10-OE-C'),
  (N'COP10-D-B2', N'NABH6-COP10-OE-D'),
  (N'COP10-E-B2', N'NABH6-COP10-OE-E'),
  (N'COP10-F-B2', N'NABH6-COP10-OE-F'),
  (N'COP10-G-B2', N'NABH6-COP10-OE-G'),
  (N'COP10-H-B2', N'NABH6-COP10-OE-H'),
  (N'COP10-I-B2', N'NABH6-COP10-OE-I'),
  (N'COP10-J-B2', N'NABH6-COP10-OE-J'),
  (N'COP10-K-B2', N'NABH6-COP10-OE-K'),
  (N'COP11-A-B2', N'NABH6-COP11-OE-A'),
  (N'COP11-B-B2', N'NABH6-COP11-OE-B'),
  (N'COP11-C-B2', N'NABH6-COP11-OE-C'),
  (N'COP11-D-B2', N'NABH6-COP11-OE-D'),
  (N'COP11-E-B2', N'NABH6-COP11-OE-E'),
  (N'COP11-F-B2', N'NABH6-COP11-OE-F'),
  (N'COP11-G-B2', N'NABH6-COP11-OE-G'),
  (N'COP11-H-B2', N'NABH6-COP11-OE-H'),
  (N'COP12-A-B2', N'NABH6-COP12-OE-A'),
  (N'COP12-B-B2', N'NABH6-COP12-OE-B'),
  (N'COP12-C-B2', N'NABH6-COP12-OE-C'),
  (N'COP12-C2-B2', N'NABH6-COP12-OE-C'),
  (N'COP12-D-B2', N'NABH6-COP12-OE-D'),
  (N'COP12-E-B2', N'NABH6-COP12-OE-E'),
  (N'COP12-F-B2', N'NABH6-COP12-OE-F'),
  (N'COP12-G-B2', N'NABH6-COP12-OE-G'),
  (N'COP12-H-B2', N'NABH6-COP12-OE-H'),
  (N'COP12-H2-B2', N'NABH6-COP12-OE-H'),
  (N'COP13-A-B2', N'NABH6-COP13-OE-A'),
  (N'COP13-B-B2', N'NABH6-COP13-OE-B'),
  (N'COP13-C-B2', N'NABH6-COP13-OE-C'),
  (N'COP13-D-B2', N'NABH6-COP13-OE-D'),
  (N'COP13-E-B2', N'NABH6-COP13-OE-E'),
  (N'COP13-F-B2', N'NABH6-COP13-OE-F'),
  (N'COP13-G-B2', N'NABH6-COP13-OE-G'),
  (N'COP13-H-B2', N'NABH6-COP13-OE-H'),
  (N'COP13-I-B2', N'NABH6-COP13-OE-I'),
  (N'COP13-J-B2', N'NABH6-COP13-OE-J'),
  (N'COP14-A-B2', N'NABH6-COP14-OE-A'),
  (N'COP14-B-B2', N'NABH6-COP14-OE-B'),
  (N'COP14-C-B2', N'NABH6-COP14-OE-C'),
  (N'COP14-D-B2', N'NABH6-COP14-OE-D'),
  (N'COP14-E-B2', N'NABH6-COP14-OE-E'),
  (N'COP14-F-B2', N'NABH6-COP14-OE-F'),
  (N'COP14-G-B2', N'NABH6-COP14-OE-G'),
  (N'COP14-H-B2', N'NABH6-COP14-OE-H'),
  (N'COP14-H2-B2', N'NABH6-COP14-OE-H'),
  (N'COP14-H3-B2', N'NABH6-COP14-OE-H'),
  (N'COP14-H4-B2', N'NABH6-COP14-OE-H'),
  (N'COP14-I-B2', N'NABH6-COP14-OE-I'),
  (N'COP14-J-B2', N'NABH6-COP14-OE-J'),
  (N'COP15-A-B2', N'NABH6-COP15-OE-A'),
  (N'COP15-B-B2', N'NABH6-COP15-OE-B'),
  (N'COP15-C-B2', N'NABH6-COP15-OE-C'),
  (N'COP15-D-B2', N'NABH6-COP15-OE-D'),
  (N'COP16-A-B2', N'NABH6-COP16-OE-A'),
  (N'COP16-B-B2', N'NABH6-COP16-OE-B'),
  (N'COP16-C-B2', N'NABH6-COP16-OE-C'),
  (N'COP16-D-B2', N'NABH6-COP16-OE-D'),
  (N'COP16-E-B2', N'NABH6-COP16-OE-E'),
  (N'COP17-A-B2', N'NABH6-COP17-OE-A'),
  (N'COP17-B-B2', N'NABH6-COP17-OE-B'),
  (N'COP17-C-B2', N'NABH6-COP17-OE-C'),
  (N'COP17-D-B2', N'NABH6-COP17-OE-D'),
  (N'COP18-A-B2', N'NABH6-COP18-OE-A'),
  (N'COP18-B-B2', N'NABH6-COP18-OE-B'),
  (N'COP18-C-B2', N'NABH6-COP18-OE-C'),
  (N'COP18-D-B2', N'NABH6-COP18-OE-D'),
  (N'COP18-D2-B2', N'NABH6-COP18-OE-D'),
  (N'COP18-E-B2', N'NABH6-COP18-OE-E'),
  (N'COP18-F-B2', N'NABH6-COP18-OE-F'),
  (N'COP18-G-B2', N'NABH6-COP18-OE-G'),
  (N'COP19-A-B2', N'NABH6-COP19-OE-A'),
  (N'COP19-B-B2', N'NABH6-COP19-OE-B'),
  (N'COP19-C-B2', N'NABH6-COP19-OE-C'),
  (N'COP19-D-B2', N'NABH6-COP19-OE-D'),
  (N'COP19-E-B2', N'NABH6-COP19-OE-E'),
  (N'COP2-A', N'NABH6-COP2-OE-A'),
  (N'COP2-B-1', N'NABH6-COP2-OE-B'),
  (N'COP2-B-2', N'NABH6-COP2-OE-B'),
  (N'COP2-C', N'NABH6-COP2-OE-C'),
  (N'COP2-D', N'NABH6-COP2-OE-D'),
  (N'COP2-E', N'NABH6-COP2-OE-E'),
  (N'COP2-F-1', N'NABH6-COP2-OE-F'),
  (N'COP2-F-2', N'NABH6-COP2-OE-F'),
  (N'COP2-F-3', N'NABH6-COP2-OE-F'),
  (N'COP2-G', N'NABH6-COP2-OE-G'),
  (N'COP2-H', N'NABH6-COP2-OE-H'),
  (N'COP2-I-1', N'NABH6-COP2-OE-I'),
  (N'COP2-I-2', N'NABH6-COP2-OE-I'),
  (N'COP20-A-B2', N'NABH6-COP20-OE-A'),
  (N'COP20-B-B2', N'NABH6-COP20-OE-B'),
  (N'COP20-C-B2', N'NABH6-COP20-OE-C'),
  (N'COP20-D-B2', N'NABH6-COP20-OE-D'),
  (N'COP20-E-B2', N'NABH6-COP20-OE-E'),
  (N'COP3-A', N'NABH6-COP3-OE-A'),
  (N'COP3-B', N'NABH6-COP3-OE-B'),
  (N'COP3-C', N'NABH6-COP3-OE-C'),
  (N'COP3-D', N'NABH6-COP3-OE-D'),
  (N'COP3-E-1', N'NABH6-COP3-OE-E'),
  (N'COP3-E-2', N'NABH6-COP3-OE-E'),
  (N'COP3-E-3', N'NABH6-COP3-OE-E'),
  (N'COP3-F', N'NABH6-COP3-OE-F'),
  (N'COP3-G', N'NABH6-COP3-OE-G'),
  (N'COP4-A', N'NABH6-COP4-OE-A'),
  (N'COP4-B', N'NABH6-COP4-OE-B'),
  (N'COP4-C', N'NABH6-COP4-OE-C'),
  (N'COP4-D', N'NABH6-COP4-OE-D'),
  (N'COP5-A', N'NABH6-COP5-OE-A'),
  (N'COP5-A-2', N'NABH6-COP5-OE-A'),
  (N'COP5-B', N'NABH6-COP5-OE-B'),
  (N'COP5-C', N'NABH6-COP5-OE-C'),
  (N'COP5-C-2', N'NABH6-COP5-OE-C'),
  (N'COP5-D', N'NABH6-COP5-OE-D'),
  (N'COP5-E', N'NABH6-COP5-OE-E'),
  (N'COP5-F', N'NABH6-COP5-OE-F'),
  (N'COP6-A', N'NABH6-COP6-OE-A'),
  (N'COP6-B', N'NABH6-COP6-OE-B'),
  (N'COP6-C', N'NABH6-COP6-OE-C'),
  (N'COP6-D-1', N'NABH6-COP6-OE-D'),
  (N'COP6-D-2', N'NABH6-COP6-OE-D'),
  (N'COP6-E-1', N'NABH6-COP6-OE-E'),
  (N'COP6-E-2', N'NABH6-COP6-OE-E'),
  (N'COP6-F', N'NABH6-COP6-OE-F'),
  (N'COP7-A', N'NABH6-COP7-OE-A'),
  (N'COP7-B-1', N'NABH6-COP7-OE-B'),
  (N'COP7-B-2', N'NABH6-COP7-OE-B'),
  (N'COP7-C-1', N'NABH6-COP7-OE-C'),
  (N'COP7-C-2', N'NABH6-COP7-OE-C'),
  (N'COP7-C-3', N'NABH6-COP7-OE-C'),
  (N'COP7-C-4', N'NABH6-COP7-OE-C'),
  (N'COP7-D-1', N'NABH6-COP7-OE-D'),
  (N'COP7-D-2', N'NABH6-COP7-OE-D'),
  (N'COP7-D-3', N'NABH6-COP7-OE-D'),
  (N'COP7-E', N'NABH6-COP7-OE-E'),
  (N'COP7-F-1', N'NABH6-COP7-OE-F'),
  (N'COP7-F-2', N'NABH6-COP7-OE-F'),
  (N'COP7-G', N'NABH6-COP7-OE-G'),
  (N'COP8-A', N'NABH6-COP8-OE-A'),
  (N'COP8-B-1', N'NABH6-COP8-OE-B'),
  (N'COP8-B-2', N'NABH6-COP8-OE-B'),
  (N'COP8-C', N'NABH6-COP8-OE-C'),
  (N'COP8-D-1', N'NABH6-COP8-OE-D'),
  (N'COP8-D-2', N'NABH6-COP8-OE-D'),
  (N'COP8-E-1', N'NABH6-COP8-OE-E'),
  (N'COP8-E-2', N'NABH6-COP8-OE-E'),
  (N'COP8-F-1', N'NABH6-COP8-OE-F'),
  (N'COP8-F-2', N'NABH6-COP8-OE-F'),
  (N'COP8-F-3', N'NABH6-COP8-OE-F'),
  (N'COP8-G', N'NABH6-COP8-OE-G'),
  (N'COP9-A', N'NABH6-COP9-OE-A'),
  (N'COP9-B-1', N'NABH6-COP9-OE-B'),
  (N'COP9-B-2', N'NABH6-COP9-OE-B'),
  (N'COP9-B-3', N'NABH6-COP9-OE-B'),
  (N'COP9-B-4', N'NABH6-COP9-OE-B'),
  (N'COP9-C-1', N'NABH6-COP9-OE-C'),
  (N'COP9-C-2', N'NABH6-COP9-OE-C'),
  (N'COP9-D', N'NABH6-COP9-OE-D'),
  (N'COP9-E', N'NABH6-COP9-OE-E'),
  (N'COP9-F', N'NABH6-COP9-OE-F'),
  (N'COP9-G', N'NABH6-COP9-OE-G'),
  (N'FMS1-A', N'NABH6-FMS1-OE-A'),
  (N'FMS1-B', N'NABH6-FMS1-OE-B'),
  (N'FMS1-C', N'NABH6-FMS1-OE-C'),
  (N'FMS1-D', N'NABH6-FMS1-OE-D'),
  (N'FMS1-E', N'NABH6-FMS1-OE-E'),
  (N'FMS2-A', N'NABH6-FMS2-OE-A'),
  (N'FMS2-B', N'NABH6-FMS2-OE-B'),
  (N'FMS2-C', N'NABH6-FMS2-OE-C'),
  (N'FMS2-D', N'NABH6-FMS2-OE-D'),
  (N'FMS2-E', N'NABH6-FMS2-OE-E'),
  (N'FMS2-F', N'NABH6-FMS2-OE-F'),
  (N'FMS3-A', N'NABH6-FMS3-OE-A'),
  (N'FMS3-B', N'NABH6-FMS3-OE-B'),
  (N'FMS3-C', N'NABH6-FMS3-OE-C'),
  (N'FMS3-D', N'NABH6-FMS3-OE-D'),
  (N'FMS3-E', N'NABH6-FMS3-OE-E'),
  (N'FMS3-F', N'NABH6-FMS3-OE-F'),
  (N'FMS4-A', N'NABH6-FMS4-OE-A'),
  (N'FMS4-B', N'NABH6-FMS4-OE-B'),
  (N'FMS4-C', N'NABH6-FMS4-OE-C'),
  (N'FMS4-D', N'NABH6-FMS4-OE-D'),
  (N'FMS4-E', N'NABH6-FMS4-OE-E'),
  (N'FMS4-F', N'NABH6-FMS4-OE-F'),
  (N'FMS4-G', N'NABH6-FMS4-OE-G'),
  (N'FMS4-H', N'NABH6-FMS4-OE-H'),
  (N'FMS5-A', N'NABH6-FMS5-OE-A'),
  (N'FMS5-B', N'NABH6-FMS5-OE-B'),
  (N'FMS5-C', N'NABH6-FMS5-OE-C'),
  (N'FMS5-D', N'NABH6-FMS5-OE-D'),
  (N'FMS5-E', N'NABH6-FMS5-OE-E'),
  (N'FMS5-F', N'NABH6-FMS5-OE-F'),
  (N'FMS5-G', N'NABH6-FMS5-OE-G'),
  (N'FMS5-H', N'NABH6-FMS5-OE-H'),
  (N'FMS6-A', N'NABH6-FMS6-OE-A'),
  (N'FMS6-B', N'NABH6-FMS6-OE-B'),
  (N'FMS6-C', N'NABH6-FMS6-OE-C'),
  (N'FMS6-D', N'NABH6-FMS6-OE-D'),
  (N'FMS6-E', N'NABH6-FMS6-OE-E'),
  (N'FMS7-A', N'NABH6-FMS7-OE-A'),
  (N'FMS7-B', N'NABH6-FMS7-OE-B'),
  (N'FMS7-C', N'NABH6-FMS7-OE-C'),
  (N'FMS7-D', N'NABH6-FMS7-OE-D'),
  (N'FMS7-E', N'NABH6-FMS7-OE-E'),
  (N'HRM1-A', N'NABH6-HRM1-OE-A'),
  (N'HRM1-B', N'NABH6-HRM1-OE-B'),
  (N'HRM1-C', N'NABH6-HRM1-OE-C'),
  (N'HRM1-D', N'NABH6-HRM1-OE-D'),
  (N'HRM1-E', N'NABH6-HRM1-OE-E'),
  (N'HRM1-F', N'NABH6-HRM1-OE-F'),
  (N'HRM1-G', N'NABH6-HRM1-OE-G'),
  (N'HRM10-A', N'NABH6-HRM10-OE-A'),
  (N'HRM10-B', N'NABH6-HRM10-OE-B'),
  (N'HRM10-C', N'NABH6-HRM10-OE-C'),
  (N'HRM10-D', N'NABH6-HRM10-OE-D'),
  (N'HRM11-A', N'NABH6-HRM11-OE-A'),
  (N'HRM11-B', N'NABH6-HRM11-OE-B'),
  (N'HRM11-C', N'NABH6-HRM11-OE-C'),
  (N'HRM11-D', N'NABH6-HRM11-OE-D'),
  (N'HRM11-E', N'NABH6-HRM11-OE-E'),
  (N'HRM11-F', N'NABH6-HRM11-OE-F'),
  (N'HRM12-A', N'NABH6-HRM12-OE-A'),
  (N'HRM12-B', N'NABH6-HRM12-OE-B'),
  (N'HRM12-C', N'NABH6-HRM12-OE-C'),
  (N'HRM12-D', N'NABH6-HRM12-OE-D'),
  (N'HRM12-E', N'NABH6-HRM12-OE-E'),
  (N'HRM12-F', N'NABH6-HRM12-OE-F'),
  (N'HRM13-A', N'NABH6-HRM13-OE-A'),
  (N'HRM13-B', N'NABH6-HRM13-OE-B'),
  (N'HRM13-C', N'NABH6-HRM13-OE-C'),
  (N'HRM13-D', N'NABH6-HRM13-OE-D'),
  (N'HRM13-E', N'NABH6-HRM13-OE-E'),
  (N'HRM2-A', N'NABH6-HRM2-OE-A'),
  (N'HRM2-B', N'NABH6-HRM2-OE-B'),
  (N'HRM2-C', N'NABH6-HRM2-OE-C'),
  (N'HRM2-D', N'NABH6-HRM2-OE-D'),
  (N'HRM3-A', N'NABH6-HRM3-OE-A'),
  (N'HRM3-B', N'NABH6-HRM3-OE-B'),
  (N'HRM3-C', N'NABH6-HRM3-OE-C'),
  (N'HRM3-D', N'NABH6-HRM3-OE-D'),
  (N'HRM3-E', N'NABH6-HRM3-OE-E'),
  (N'HRM3-F', N'NABH6-HRM3-OE-F'),
  (N'HRM3-G', N'NABH6-HRM3-OE-G'),
  (N'HRM3-H', N'NABH6-HRM3-OE-H'),
  (N'HRM3-I', N'NABH6-HRM3-OE-I'),
  (N'HRM3-J', N'NABH6-HRM3-OE-J'),
  (N'HRM4-A', N'NABH6-HRM4-OE-A'),
  (N'HRM4-B', N'NABH6-HRM4-OE-B'),
  (N'HRM4-C', N'NABH6-HRM4-OE-C'),
  (N'HRM4-D', N'NABH6-HRM4-OE-D'),
  (N'HRM4-E', N'NABH6-HRM4-OE-E'),
  (N'HRM4-F', N'NABH6-HRM4-OE-F'),
  (N'HRM5-A', N'NABH6-HRM5-OE-A'),
  (N'HRM5-B', N'NABH6-HRM5-OE-B'),
  (N'HRM5-C', N'NABH6-HRM5-OE-C'),
  (N'HRM5-D', N'NABH6-HRM5-OE-D'),
  (N'HRM5-E', N'NABH6-HRM5-OE-E'),
  (N'HRM5-F', N'NABH6-HRM5-OE-F'),
  (N'HRM6-A', N'NABH6-HRM6-OE-A'),
  (N'HRM6-B', N'NABH6-HRM6-OE-B'),
  (N'HRM6-C', N'NABH6-HRM6-OE-C'),
  (N'HRM6-D', N'NABH6-HRM6-OE-D'),
  (N'HRM6-E', N'NABH6-HRM6-OE-E'),
  (N'HRM6-F', N'NABH6-HRM6-OE-F'),
  (N'HRM6-G', N'NABH6-HRM6-OE-G'),
  (N'HRM7-A', N'NABH6-HRM7-OE-A'),
  (N'HRM7-B', N'NABH6-HRM7-OE-B'),
  (N'HRM7-C', N'NABH6-HRM7-OE-C'),
  (N'HRM7-D', N'NABH6-HRM7-OE-D'),
  (N'HRM7-E', N'NABH6-HRM7-OE-E'),
  (N'HRM8-A', N'NABH6-HRM8-OE-A'),
  (N'HRM8-B', N'NABH6-HRM8-OE-B'),
  (N'HRM8-C', N'NABH6-HRM8-OE-C'),
  (N'HRM8-D', N'NABH6-HRM8-OE-D'),
  (N'HRM8-E', N'NABH6-HRM8-OE-E'),
  (N'HRM8-F', N'NABH6-HRM8-OE-F'),
  (N'HRM9-A', N'NABH6-HRM9-OE-A'),
  (N'HRM9-B', N'NABH6-HRM9-OE-B'),
  (N'HRM9-C', N'NABH6-HRM9-OE-C'),
  (N'HRM9-D', N'NABH6-HRM9-OE-D'),
  (N'IMS1-A', N'NABH6-IMS1-OE-A'),
  (N'IMS1-B', N'NABH6-IMS1-OE-B'),
  (N'IMS1-C', N'NABH6-IMS1-OE-C'),
  (N'IMS1-D', N'NABH6-IMS1-OE-D'),
  (N'IMS1-E', N'NABH6-IMS1-OE-E'),
  (N'IMS1-F', N'NABH6-IMS1-OE-F'),
  (N'IMS1-G', N'NABH6-IMS1-OE-G'),
  (N'IMS1-H', N'NABH6-IMS1-OE-H'),
  (N'IMS2-A', N'NABH6-IMS2-OE-A'),
  (N'IMS2-B', N'NABH6-IMS2-OE-B'),
  (N'IMS2-C', N'NABH6-IMS2-OE-C'),
  (N'IMS2-D', N'NABH6-IMS2-OE-D'),
  (N'IMS2-E', N'NABH6-IMS2-OE-E'),
  (N'IMS3-A', N'NABH6-IMS3-OE-A'),
  (N'IMS3-B', N'NABH6-IMS3-OE-B'),
  (N'IMS3-C', N'NABH6-IMS3-OE-C'),
  (N'IMS3-D', N'NABH6-IMS3-OE-D'),
  (N'IMS3-E', N'NABH6-IMS3-OE-E'),
  (N'IMS3-F', N'NABH6-IMS3-OE-F'),
  (N'IMS3-G', N'NABH6-IMS3-OE-G'),
  (N'IMS4-A', N'NABH6-IMS4-OE-A'),
  (N'IMS4-B', N'NABH6-IMS4-OE-B'),
  (N'IMS4-C', N'NABH6-IMS4-OE-C'),
  (N'IMS4-D', N'NABH6-IMS4-OE-D'),
  (N'IMS4-E', N'NABH6-IMS4-OE-E'),
  (N'IMS4-F', N'NABH6-IMS4-OE-F'),
  (N'IMS4-G', N'NABH6-IMS4-OE-G'),
  (N'IMS4-H', N'NABH6-IMS4-OE-H'),
  (N'IMS5-A', N'NABH6-IMS5-OE-A'),
  (N'IMS5-B', N'NABH6-IMS5-OE-B'),
  (N'IMS5-C', N'NABH6-IMS5-OE-C'),
  (N'IMS5-D', N'NABH6-IMS5-OE-D'),
  (N'IMS5-E', N'NABH6-IMS5-OE-E'),
  (N'IMS5-F', N'NABH6-IMS5-OE-F'),
  (N'IMS6-A', N'NABH6-IMS6-OE-A'),
  (N'IMS6-B', N'NABH6-IMS6-OE-B'),
  (N'IMS6-C', N'NABH6-IMS6-OE-C'),
  (N'IMS6-D', N'NABH6-IMS6-OE-D'),
  (N'IMS7-A', N'NABH6-IMS7-OE-A'),
  (N'IMS7-B', N'NABH6-IMS7-OE-B'),
  (N'IMS7-C', N'NABH6-IMS7-OE-C'),
  (N'IMS7-D', N'NABH6-IMS7-OE-D'),
  (N'IMS7-E', N'NABH6-IMS7-OE-E'),
  (N'IMS7-F', N'NABH6-IMS7-OE-F'),
  (N'IMS7-G', N'NABH6-IMS7-OE-G'),
  (N'IPC-01-A', N'NABH6-IPC1-OE-A'),
  (N'IPC-01-B', N'NABH6-IPC1-OE-B'),
  (N'IPC-01-C', N'NABH6-IPC1-OE-C'),
  (N'IPC-01-D', N'NABH6-IPC1-OE-D'),
  (N'IPC-01-E', N'NABH6-IPC1-OE-E'),
  (N'IPC-01-F', N'NABH6-IPC1-OE-F'),
  (N'IPC-01-G', N'NABH6-IPC1-OE-G'),
  (N'IPC-01-H', N'NABH6-IPC1-OE-H'),
  (N'IPC-01-I', N'NABH6-IPC1-OE-I'),
  (N'IPC-01-J', N'NABH6-IPC1-OE-J'),
  (N'IPC-02-A', N'NABH6-IPC2-OE-A'),
  (N'IPC-02-B', N'NABH6-IPC2-OE-B'),
  (N'IPC-02-C', N'NABH6-IPC2-OE-C'),
  (N'IPC-02-D', N'NABH6-IPC2-OE-D'),
  (N'IPC-03-A', N'NABH6-IPC3-OE-A'),
  (N'IPC-03-B', N'NABH6-IPC3-OE-B'),
  (N'IPC-03-C', N'NABH6-IPC3-OE-C'),
  (N'IPC-03-D', N'NABH6-IPC3-OE-D'),
  (N'IPC-03-E', N'NABH6-IPC3-OE-E'),
  (N'IPC-03-F', N'NABH6-IPC3-OE-F'),
  (N'IPC-04-A', N'NABH6-IPC4-OE-A'),
  (N'IPC-04-B', N'NABH6-IPC4-OE-B'),
  (N'IPC-04-C', N'NABH6-IPC4-OE-C'),
  (N'IPC-04-D', N'NABH6-IPC4-OE-D'),
  (N'IPC-04-E', N'NABH6-IPC4-OE-E'),
  (N'IPC-04-F', N'NABH6-IPC4-OE-F'),
  (N'IPC-05-A', N'NABH6-IPC5-OE-A'),
  (N'IPC-05-B', N'NABH6-IPC5-OE-B'),
  (N'IPC-05-C', N'NABH6-IPC5-OE-C'),
  (N'IPC-05-D', N'NABH6-IPC5-OE-D'),
  (N'IPC-06-A', N'NABH6-IPC6-OE-A'),
  (N'IPC-06-B', N'NABH6-IPC6-OE-B'),
  (N'IPC-06-C', N'NABH6-IPC6-OE-C'),
  (N'IPC-06-D', N'NABH6-IPC6-OE-D'),
  (N'IPC-06-E', N'NABH6-IPC6-OE-E'),
  (N'IPC-06-F', N'NABH6-IPC6-OE-F'),
  (N'IPC-06-G', N'NABH6-IPC6-OE-G'),
  (N'IPC-06-H', N'NABH6-IPC6-OE-H'),
  (N'IPC-06-I', N'NABH6-IPC6-OE-I'),
  (N'IPC-07-A', N'NABH6-IPC7-OE-A'),
  (N'IPC-07-B', N'NABH6-IPC7-OE-B'),
  (N'IPC-07-C', N'NABH6-IPC7-OE-C'),
  (N'IPC-07-D', N'NABH6-IPC7-OE-D'),
  (N'IPC-07-E', N'NABH6-IPC7-OE-E'),
  (N'IPC-08-A', N'NABH6-IPC8-OE-A'),
  (N'IPC-08-B', N'NABH6-IPC8-OE-B'),
  (N'IPC-08-C', N'NABH6-IPC8-OE-C'),
  (N'IPC-08-D', N'NABH6-IPC8-OE-D'),
  (N'IPC-08-E', N'NABH6-IPC8-OE-E'),
  (N'MOM1-A', N'NABH6-MOM1-OE-A'),
  (N'MOM1-B', N'NABH6-MOM1-OE-B'),
  (N'MOM1-C', N'NABH6-MOM1-OE-C');
INSERT #som(obl_code, src_id) VALUES
  (N'MOM1-D', N'NABH6-MOM1-OE-D'),
  (N'MOM1-E', N'NABH6-MOM1-OE-E'),
  (N'MOM10-A', N'NABH6-MOM10-OE-A'),
  (N'MOM10-B', N'NABH6-MOM10-OE-B'),
  (N'MOM10-C', N'NABH6-MOM10-OE-C'),
  (N'MOM10-D', N'NABH6-MOM10-OE-D'),
  (N'MOM10-E', N'NABH6-MOM10-OE-E'),
  (N'MOM11-A', N'NABH6-MOM11-OE-A'),
  (N'MOM11-B', N'NABH6-MOM11-OE-B'),
  (N'MOM11-C', N'NABH6-MOM11-OE-C'),
  (N'MOM11-D', N'NABH6-MOM11-OE-D'),
  (N'MOM11-E', N'NABH6-MOM11-OE-E'),
  (N'MOM2-A', N'NABH6-MOM2-OE-A'),
  (N'MOM2-B', N'NABH6-MOM2-OE-B'),
  (N'MOM2-C', N'NABH6-MOM2-OE-C'),
  (N'MOM2-D', N'NABH6-MOM2-OE-D'),
  (N'MOM2-E', N'NABH6-MOM2-OE-E'),
  (N'MOM2-F', N'NABH6-MOM2-OE-F'),
  (N'MOM3-A', N'NABH6-MOM3-OE-A'),
  (N'MOM3-B', N'NABH6-MOM3-OE-B'),
  (N'MOM3-C', N'NABH6-MOM3-OE-C'),
  (N'MOM3-D', N'NABH6-MOM3-OE-D'),
  (N'MOM3-E', N'NABH6-MOM3-OE-E'),
  (N'MOM3-F', N'NABH6-MOM3-OE-F'),
  (N'MOM3-G', N'NABH6-MOM3-OE-G'),
  (N'MOM4-A', N'NABH6-MOM4-OE-A'),
  (N'MOM4-B', N'NABH6-MOM4-OE-B'),
  (N'MOM4-C', N'NABH6-MOM4-OE-C'),
  (N'MOM4-D', N'NABH6-MOM4-OE-D'),
  (N'MOM4-E', N'NABH6-MOM4-OE-E'),
  (N'MOM4-F', N'NABH6-MOM4-OE-F'),
  (N'MOM4-G', N'NABH6-MOM4-OE-G'),
  (N'MOM4-H', N'NABH6-MOM4-OE-H'),
  (N'MOM5-A', N'NABH6-MOM5-OE-A'),
  (N'MOM5-B', N'NABH6-MOM5-OE-B'),
  (N'MOM5-C', N'NABH6-MOM5-OE-C'),
  (N'MOM5-D', N'NABH6-MOM5-OE-D'),
  (N'MOM6-A', N'NABH6-MOM6-OE-A'),
  (N'MOM6-B', N'NABH6-MOM6-OE-B'),
  (N'MOM6-C', N'NABH6-MOM6-OE-C'),
  (N'MOM6-D', N'NABH6-MOM6-OE-D'),
  (N'MOM6-E', N'NABH6-MOM6-OE-E'),
  (N'MOM6-F', N'NABH6-MOM6-OE-F'),
  (N'MOM7-A', N'NABH6-MOM7-OE-A'),
  (N'MOM7-B', N'NABH6-MOM7-OE-B'),
  (N'MOM7-C', N'NABH6-MOM7-OE-C'),
  (N'MOM7-D', N'NABH6-MOM7-OE-D'),
  (N'MOM7-E', N'NABH6-MOM7-OE-E'),
  (N'MOM7-F', N'NABH6-MOM7-OE-F'),
  (N'MOM7-G', N'NABH6-MOM7-OE-G'),
  (N'MOM7-H', N'NABH6-MOM7-OE-H'),
  (N'MOM7-I', N'NABH6-MOM7-OE-I'),
  (N'MOM7-J', N'NABH6-MOM7-OE-J'),
  (N'MOM7-K', N'NABH6-MOM7-OE-K'),
  (N'MOM8-A', N'NABH6-MOM8-OE-A'),
  (N'MOM8-B', N'NABH6-MOM8-OE-B'),
  (N'MOM8-C', N'NABH6-MOM8-OE-C'),
  (N'MOM8-D', N'NABH6-MOM8-OE-D'),
  (N'MOM8-E', N'NABH6-MOM8-OE-E'),
  (N'MOM8-F', N'NABH6-MOM8-OE-F'),
  (N'MOM9-A', N'NABH6-MOM9-OE-A'),
  (N'MOM9-B', N'NABH6-MOM9-OE-B'),
  (N'MOM9-C', N'NABH6-MOM9-OE-C'),
  (N'MOM9-D', N'NABH6-MOM9-OE-D'),
  (N'MOM9-E', N'NABH6-MOM9-OE-E'),
  (N'PRE1-A', N'NABH6-PRE1-OE-A'),
  (N'PRE1-B', N'NABH6-PRE1-OE-B'),
  (N'PRE1-C', N'NABH6-PRE1-OE-C'),
  (N'PRE1-D', N'NABH6-PRE1-OE-D'),
  (N'PRE1-E', N'NABH6-PRE1-OE-E'),
  (N'PRE2-A', N'NABH6-PRE2-OE-A'),
  (N'PRE2-B', N'NABH6-PRE2-OE-B'),
  (N'PRE2-C', N'NABH6-PRE2-OE-C'),
  (N'PRE2-D', N'NABH6-PRE2-OE-D'),
  (N'PRE2-E', N'NABH6-PRE2-OE-E'),
  (N'PRE2-F', N'NABH6-PRE2-OE-F'),
  (N'PRE2-G', N'NABH6-PRE2-OE-G'),
  (N'PRE2-H', N'NABH6-PRE2-OE-H'),
  (N'PRE2-I', N'NABH6-PRE2-OE-I'),
  (N'PRE2-J', N'NABH6-PRE2-OE-J'),
  (N'PRE2-K', N'NABH6-PRE2-OE-K'),
  (N'PRE2-L', N'NABH6-PRE2-OE-L'),
  (N'PRE3-A', N'NABH6-PRE3-OE-A'),
  (N'PRE3-B', N'NABH6-PRE3-OE-B'),
  (N'PRE3-C', N'NABH6-PRE3-OE-C'),
  (N'PRE3-D', N'NABH6-PRE3-OE-D'),
  (N'PRE3-E', N'NABH6-PRE3-OE-E'),
  (N'PRE4-A', N'NABH6-PRE4-OE-A'),
  (N'PRE4-B', N'NABH6-PRE4-OE-B'),
  (N'PRE4-C', N'NABH6-PRE4-OE-C'),
  (N'PRE4-D', N'NABH6-PRE4-OE-D'),
  (N'PRE4-E', N'NABH6-PRE4-OE-E'),
  (N'PRE5-A', N'NABH6-PRE5-OE-A'),
  (N'PRE5-B', N'NABH6-PRE5-OE-B'),
  (N'PRE5-C', N'NABH6-PRE5-OE-C'),
  (N'PRE5-D', N'NABH6-PRE5-OE-D'),
  (N'PRE5-E', N'NABH6-PRE5-OE-E'),
  (N'PRE5-F', N'NABH6-PRE5-OE-F'),
  (N'PRE5-G', N'NABH6-PRE5-OE-G'),
  (N'PRE5-H', N'NABH6-PRE5-OE-H'),
  (N'PRE5-I', N'NABH6-PRE5-OE-I'),
  (N'PRE5-J', N'NABH6-PRE5-OE-J'),
  (N'PRE6-A', N'NABH6-PRE6-OE-A'),
  (N'PRE6-B', N'NABH6-PRE6-OE-B'),
  (N'PRE6-C', N'NABH6-PRE6-OE-C'),
  (N'PRE6-D', N'NABH6-PRE6-OE-D'),
  (N'PRE7-A', N'NABH6-PRE7-OE-A'),
  (N'PRE7-B', N'NABH6-PRE7-OE-B'),
  (N'PRE7-C', N'NABH6-PRE7-OE-C'),
  (N'PRE7-D', N'NABH6-PRE7-OE-D'),
  (N'PRE7-E', N'NABH6-PRE7-OE-E'),
  (N'PRE7-F', N'NABH6-PRE7-OE-F'),
  (N'PRE8-A', N'NABH6-PRE8-OE-A'),
  (N'PRE8-B', N'NABH6-PRE8-OE-B'),
  (N'PRE8-C', N'NABH6-PRE8-OE-C'),
  (N'PRE8-D', N'NABH6-PRE8-OE-D'),
  (N'PRE8-E', N'NABH6-PRE8-OE-E'),
  (N'PSQ1-A', N'NABH6-PSQ1-OE-A'),
  (N'PSQ1-B', N'NABH6-PSQ1-OE-B'),
  (N'PSQ1-C', N'NABH6-PSQ1-OE-C'),
  (N'PSQ1-D', N'NABH6-PSQ1-OE-D'),
  (N'PSQ1-E', N'NABH6-PSQ1-OE-E'),
  (N'PSQ1-F', N'NABH6-PSQ1-OE-F'),
  (N'PSQ1-G', N'NABH6-PSQ1-OE-G'),
  (N'PSQ2-A', N'NABH6-PSQ2-OE-A'),
  (N'PSQ2-B', N'NABH6-PSQ2-OE-B'),
  (N'PSQ2-C', N'NABH6-PSQ2-OE-C'),
  (N'PSQ2-D', N'NABH6-PSQ2-OE-D'),
  (N'PSQ2-E', N'NABH6-PSQ2-OE-E'),
  (N'PSQ2-F', N'NABH6-PSQ2-OE-F'),
  (N'PSQ2-G', N'NABH6-PSQ2-OE-G'),
  (N'PSQ2-H', N'NABH6-PSQ2-OE-H'),
  (N'PSQ2-I', N'NABH6-PSQ2-OE-I'),
  (N'PSQ3-A', N'NABH6-PSQ3-OE-A'),
  (N'PSQ3-B', N'NABH6-PSQ3-OE-B'),
  (N'PSQ3-C', N'NABH6-PSQ3-OE-C'),
  (N'PSQ3-D', N'NABH6-PSQ3-OE-D'),
  (N'PSQ3-E', N'NABH6-PSQ3-OE-E'),
  (N'PSQ3-F', N'NABH6-PSQ3-OE-F'),
  (N'PSQ3-G', N'NABH6-PSQ3-OE-G'),
  (N'PSQ3-H', N'NABH6-PSQ3-OE-H'),
  (N'PSQ4-A', N'NABH6-PSQ4-OE-A'),
  (N'PSQ4-B', N'NABH6-PSQ4-OE-B'),
  (N'PSQ4-C', N'NABH6-PSQ4-OE-C'),
  (N'PSQ4-D', N'NABH6-PSQ4-OE-D'),
  (N'PSQ5-A', N'NABH6-PSQ5-OE-A'),
  (N'PSQ5-B', N'NABH6-PSQ5-OE-B'),
  (N'PSQ5-C', N'NABH6-PSQ5-OE-C'),
  (N'PSQ5-D', N'NABH6-PSQ5-OE-D'),
  (N'PSQ5-E', N'NABH6-PSQ5-OE-E'),
  (N'PSQ5-F', N'NABH6-PSQ5-OE-F'),
  (N'PSQ6-A', N'NABH6-PSQ6-OE-A'),
  (N'PSQ6-B', N'NABH6-PSQ6-OE-B'),
  (N'PSQ6-C', N'NABH6-PSQ6-OE-C'),
  (N'PSQ6-D', N'NABH6-PSQ6-OE-D'),
  (N'PSQ6-E', N'NABH6-PSQ6-OE-E'),
  (N'PSQ6-F', N'NABH6-PSQ6-OE-F'),
  (N'PSQ7-A', N'NABH6-PSQ7-OE-A'),
  (N'PSQ7-B', N'NABH6-PSQ7-OE-B'),
  (N'PSQ7-C', N'NABH6-PSQ7-OE-C'),
  (N'PSQ7-D', N'NABH6-PSQ7-OE-D'),
  (N'PSQ7-E', N'NABH6-PSQ7-OE-E'),
  (N'PSQ7-F', N'NABH6-PSQ7-OE-F'),
  (N'ROM1-A', N'NABH6-ROM1-OE-A'),
  (N'ROM1-B', N'NABH6-ROM1-OE-B'),
  (N'ROM1-C', N'NABH6-ROM1-OE-C'),
  (N'ROM1-D', N'NABH6-ROM1-OE-D'),
  (N'ROM1-E', N'NABH6-ROM1-OE-E'),
  (N'ROM1-F', N'NABH6-ROM1-OE-F'),
  (N'ROM1-G', N'NABH6-ROM1-OE-G'),
  (N'ROM1-H', N'NABH6-ROM1-OE-H'),
  (N'ROM1-I', N'NABH6-ROM1-OE-I'),
  (N'ROM2-A', N'NABH6-ROM2-OE-A'),
  (N'ROM2-B', N'NABH6-ROM2-OE-B'),
  (N'ROM2-C', N'NABH6-ROM2-OE-C'),
  (N'ROM2-D', N'NABH6-ROM2-OE-D'),
  (N'ROM3-A', N'NABH6-ROM3-OE-A'),
  (N'ROM3-B', N'NABH6-ROM3-OE-B'),
  (N'ROM3-C', N'NABH6-ROM3-OE-C'),
  (N'ROM3-D', N'NABH6-ROM3-OE-D'),
  (N'ROM3-E', N'NABH6-ROM3-OE-E'),
  (N'ROM3-F', N'NABH6-ROM3-OE-F'),
  (N'ROM3-G', N'NABH6-ROM3-OE-G'),
  (N'ROM4-A', N'NABH6-ROM4-OE-A'),
  (N'ROM4-B', N'NABH6-ROM4-OE-B'),
  (N'ROM4-C', N'NABH6-ROM4-OE-C'),
  (N'ROM4-D', N'NABH6-ROM4-OE-D'),
  (N'ROM4-E', N'NABH6-ROM4-OE-E'),
  (N'ROM5-A', N'NABH6-ROM5-OE-A'),
  (N'ROM5-B', N'NABH6-ROM5-OE-B'),
  (N'ROM5-C', N'NABH6-ROM5-OE-C'),
  (N'ROM5-D', N'NABH6-ROM5-OE-D'),
  (N'ROM5-E', N'NABH6-ROM5-OE-E'),
  (N'ROM5-F', N'NABH6-ROM5-OE-F'),
  (N'ROM6-A', N'NABH6-ROM6-OE-A'),
  (N'ROM6-B', N'NABH6-ROM6-OE-B'),
  (N'ROM6-C', N'NABH6-ROM6-OE-C'),
  (N'ROM6-D', N'NABH6-ROM6-OE-D'),
  (N'ROM6-E', N'NABH6-ROM6-OE-E'),
  (N'ROM6-F', N'NABH6-ROM6-OE-F');
INSERT #psm(prac_code, src_id) VALUES
  (N'AAC-PT-001', N'NABH6-AAC1-OE-A'),
  (N'AAC-PT-001', N'NABH6-AAC1-OE-B'),
  (N'AAC-PT-001', N'NABH6-AAC1-OE-C'),
  (N'AAC-PT-001', N'NABH6-AAC1-OE-D'),
  (N'AAC-PT-002', N'NABH6-AAC2-OE-A'),
  (N'AAC-PT-002', N'NABH6-AAC2-OE-B'),
  (N'AAC-PT-002', N'NABH6-AAC2-OE-C'),
  (N'AAC-PT-002', N'NABH6-AAC2-OE-D'),
  (N'AAC-PT-002', N'NABH6-AAC2-OE-E'),
  (N'AAC-PT-003', N'NABH6-AAC3-OE-A'),
  (N'AAC-PT-003', N'NABH6-AAC3-OE-B'),
  (N'AAC-PT-003', N'NABH6-AAC3-OE-C'),
  (N'AAC-PT-003', N'NABH6-AAC3-OE-D'),
  (N'AAC-PT-004', N'NABH6-AAC4-OE-A'),
  (N'AAC-PT-004', N'NABH6-AAC4-OE-B'),
  (N'AAC-PT-004', N'NABH6-AAC4-OE-C'),
  (N'AAC-PT-004', N'NABH6-AAC4-OE-D'),
  (N'AAC-PT-004', N'NABH6-AAC4-OE-E'),
  (N'AAC-PT-004', N'NABH6-AAC4-OE-F'),
  (N'AAC-PT-004', N'NABH6-AAC4-OE-G'),
  (N'AAC-PT-005', N'NABH6-AAC5-OE-A'),
  (N'AAC-PT-005', N'NABH6-AAC5-OE-B'),
  (N'AAC-PT-005', N'NABH6-AAC5-OE-C'),
  (N'AAC-PT-005', N'NABH6-AAC5-OE-D'),
  (N'AAC-PT-005', N'NABH6-AAC5-OE-E'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-A'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-B'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-C'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-D'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-E'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-F'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-G'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-H'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-I'),
  (N'AAC-PT-006', N'NABH6-AAC6-OE-J'),
  (N'AAC-PT-006', N'NABH6-AAC7-OE-A'),
  (N'AAC-PT-006', N'NABH6-AAC7-OE-B'),
  (N'AAC-PT-006', N'NABH6-AAC7-OE-C'),
  (N'AAC-PT-006', N'NABH6-AAC7-OE-D'),
  (N'AAC-PT-006', N'NABH6-AAC7-OE-E'),
  (N'AAC-PT-006', N'NABH6-AAC7-OE-F'),
  (N'AAC-PT-006', N'NABH6-AAC7-OE-G'),
  (N'AAC-PT-007', N'NABH6-AAC7-OE-A'),
  (N'AAC-PT-007', N'NABH6-AAC7-OE-B'),
  (N'AAC-PT-007', N'NABH6-AAC7-OE-C'),
  (N'AAC-PT-007', N'NABH6-AAC7-OE-D'),
  (N'AAC-PT-007', N'NABH6-AAC7-OE-E'),
  (N'AAC-PT-007', N'NABH6-AAC7-OE-F'),
  (N'AAC-PT-007', N'NABH6-AAC7-OE-G'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-A'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-B'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-C'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-D'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-E'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-F'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-G'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-H'),
  (N'AAC-PT-008', N'NABH6-AAC8-OE-I'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-A'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-B'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-C'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-D'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-E'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-F'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-G'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-H'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-I'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-J'),
  (N'AAC-PT-009', N'NABH6-AAC9-OE-K'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-A'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-B'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-C'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-D'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-E'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-F'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-G'),
  (N'AAC-PT-010', N'NABH6-AAC10-OE-H'),
  (N'AAC-PT-011', N'NABH6-AAC11-OE-A'),
  (N'AAC-PT-011', N'NABH6-AAC11-OE-B'),
  (N'AAC-PT-011', N'NABH6-AAC11-OE-C'),
  (N'AAC-PT-011', N'NABH6-AAC11-OE-D'),
  (N'AAC-PT-011', N'NABH6-AAC11-OE-E'),
  (N'AAC-PT-012', N'NABH6-AAC12-OE-A'),
  (N'AAC-PT-012', N'NABH6-AAC12-OE-B'),
  (N'AAC-PT-012', N'NABH6-AAC12-OE-C'),
  (N'AAC-PT-012', N'NABH6-AAC12-OE-D'),
  (N'AAC-PT-012', N'NABH6-AAC12-OE-E'),
  (N'AAC-PT-012', N'NABH6-AAC12-OE-F'),
  (N'AAC-PT-012', N'NABH6-AAC12-OE-G'),
  (N'AAC-PT-013', N'NABH6-AAC13-OE-A'),
  (N'AAC-PT-013', N'NABH6-AAC13-OE-B'),
  (N'AAC-PT-013', N'NABH6-AAC13-OE-C'),
  (N'AAC-PT-013', N'NABH6-AAC13-OE-D'),
  (N'AAC-PT-013', N'NABH6-AAC13-OE-E'),
  (N'COP-PT-001', N'NABH6-COP1-OE-A'),
  (N'COP-PT-001', N'NABH6-COP1-OE-B'),
  (N'COP-PT-001', N'NABH6-COP1-OE-C'),
  (N'COP-PT-001', N'NABH6-COP1-OE-D'),
  (N'COP-PT-001', N'NABH6-COP1-OE-E'),
  (N'COP-PT-001', N'NABH6-COP1-OE-F'),
  (N'COP-PT-002', N'NABH6-COP2-OE-A'),
  (N'COP-PT-002', N'NABH6-COP2-OE-B'),
  (N'COP-PT-002', N'NABH6-COP2-OE-C'),
  (N'COP-PT-002', N'NABH6-COP2-OE-D'),
  (N'COP-PT-002', N'NABH6-COP2-OE-E'),
  (N'COP-PT-002', N'NABH6-COP2-OE-F'),
  (N'COP-PT-002', N'NABH6-COP2-OE-G'),
  (N'COP-PT-002', N'NABH6-COP2-OE-H'),
  (N'COP-PT-002', N'NABH6-COP2-OE-I'),
  (N'COP-PT-003', N'NABH6-COP3-OE-A'),
  (N'COP-PT-003', N'NABH6-COP3-OE-B'),
  (N'COP-PT-003', N'NABH6-COP3-OE-C'),
  (N'COP-PT-003', N'NABH6-COP3-OE-D'),
  (N'COP-PT-003', N'NABH6-COP3-OE-E'),
  (N'COP-PT-003', N'NABH6-COP3-OE-F'),
  (N'COP-PT-003', N'NABH6-COP3-OE-G'),
  (N'COP-PT-004', N'NABH6-COP4-OE-A'),
  (N'COP-PT-004', N'NABH6-COP4-OE-B'),
  (N'COP-PT-004', N'NABH6-COP4-OE-C'),
  (N'COP-PT-004', N'NABH6-COP4-OE-D'),
  (N'COP-PT-005', N'NABH6-COP5-OE-A'),
  (N'COP-PT-005', N'NABH6-COP5-OE-B'),
  (N'COP-PT-005', N'NABH6-COP5-OE-C'),
  (N'COP-PT-005', N'NABH6-COP5-OE-D'),
  (N'COP-PT-005', N'NABH6-COP5-OE-E'),
  (N'COP-PT-005', N'NABH6-COP5-OE-F'),
  (N'COP-PT-006', N'NABH6-COP6-OE-A'),
  (N'COP-PT-006', N'NABH6-COP6-OE-B'),
  (N'COP-PT-006', N'NABH6-COP6-OE-C'),
  (N'COP-PT-006', N'NABH6-COP6-OE-D'),
  (N'COP-PT-006', N'NABH6-COP6-OE-E'),
  (N'COP-PT-006', N'NABH6-COP6-OE-F'),
  (N'COP-PT-007', N'NABH6-COP7-OE-A'),
  (N'COP-PT-007', N'NABH6-COP7-OE-B'),
  (N'COP-PT-007', N'NABH6-COP7-OE-C'),
  (N'COP-PT-007', N'NABH6-COP7-OE-D'),
  (N'COP-PT-007', N'NABH6-COP7-OE-E'),
  (N'COP-PT-007', N'NABH6-COP7-OE-F'),
  (N'COP-PT-007', N'NABH6-COP7-OE-G'),
  (N'COP-PT-008', N'NABH6-COP8-OE-A'),
  (N'COP-PT-008', N'NABH6-COP8-OE-B'),
  (N'COP-PT-008', N'NABH6-COP8-OE-C'),
  (N'COP-PT-008', N'NABH6-COP8-OE-D'),
  (N'COP-PT-008', N'NABH6-COP8-OE-E'),
  (N'COP-PT-008', N'NABH6-COP8-OE-F'),
  (N'COP-PT-008', N'NABH6-COP8-OE-G'),
  (N'COP-PT-009', N'NABH6-COP9-OE-A'),
  (N'COP-PT-009', N'NABH6-COP9-OE-B'),
  (N'COP-PT-009', N'NABH6-COP9-OE-C'),
  (N'COP-PT-009', N'NABH6-COP9-OE-D'),
  (N'COP-PT-009', N'NABH6-COP9-OE-E'),
  (N'COP-PT-009', N'NABH6-COP9-OE-F'),
  (N'COP-PT-009', N'NABH6-COP9-OE-G'),
  (N'COP-PT-010', N'NABH6-COP10-OE-A'),
  (N'COP-PT-010', N'NABH6-COP10-OE-B'),
  (N'COP-PT-010', N'NABH6-COP10-OE-C'),
  (N'COP-PT-010', N'NABH6-COP10-OE-D'),
  (N'COP-PT-010', N'NABH6-COP10-OE-E'),
  (N'COP-PT-010', N'NABH6-COP10-OE-F'),
  (N'COP-PT-010', N'NABH6-COP10-OE-G'),
  (N'COP-PT-010', N'NABH6-COP10-OE-H'),
  (N'COP-PT-010', N'NABH6-COP10-OE-I'),
  (N'COP-PT-010', N'NABH6-COP10-OE-J'),
  (N'COP-PT-010', N'NABH6-COP10-OE-K'),
  (N'COP-PT-011', N'NABH6-COP11-OE-A'),
  (N'COP-PT-011', N'NABH6-COP11-OE-B'),
  (N'COP-PT-011', N'NABH6-COP11-OE-C'),
  (N'COP-PT-011', N'NABH6-COP11-OE-D'),
  (N'COP-PT-011', N'NABH6-COP11-OE-E'),
  (N'COP-PT-011', N'NABH6-COP11-OE-F'),
  (N'COP-PT-011', N'NABH6-COP11-OE-G'),
  (N'COP-PT-011', N'NABH6-COP11-OE-H'),
  (N'COP-PT-012', N'NABH6-COP12-OE-A'),
  (N'COP-PT-012', N'NABH6-COP12-OE-B'),
  (N'COP-PT-012', N'NABH6-COP12-OE-C'),
  (N'COP-PT-012', N'NABH6-COP12-OE-D'),
  (N'COP-PT-012', N'NABH6-COP12-OE-E'),
  (N'COP-PT-012', N'NABH6-COP12-OE-F'),
  (N'COP-PT-012', N'NABH6-COP12-OE-G'),
  (N'COP-PT-012', N'NABH6-COP12-OE-H'),
  (N'COP-PT-013', N'NABH6-COP13-OE-A'),
  (N'COP-PT-013', N'NABH6-COP13-OE-B'),
  (N'COP-PT-013', N'NABH6-COP13-OE-C'),
  (N'COP-PT-013', N'NABH6-COP13-OE-D'),
  (N'COP-PT-013', N'NABH6-COP13-OE-E'),
  (N'COP-PT-013', N'NABH6-COP13-OE-F'),
  (N'COP-PT-013', N'NABH6-COP13-OE-G'),
  (N'COP-PT-013', N'NABH6-COP13-OE-H'),
  (N'COP-PT-013', N'NABH6-COP13-OE-I'),
  (N'COP-PT-013', N'NABH6-COP13-OE-J'),
  (N'COP-PT-014', N'NABH6-COP14-OE-A'),
  (N'COP-PT-014', N'NABH6-COP14-OE-B'),
  (N'COP-PT-014', N'NABH6-COP14-OE-C'),
  (N'COP-PT-014', N'NABH6-COP14-OE-D'),
  (N'COP-PT-014', N'NABH6-COP14-OE-E'),
  (N'COP-PT-014', N'NABH6-COP14-OE-F'),
  (N'COP-PT-014', N'NABH6-COP14-OE-G'),
  (N'COP-PT-014', N'NABH6-COP14-OE-H'),
  (N'COP-PT-014', N'NABH6-COP14-OE-I'),
  (N'COP-PT-014', N'NABH6-COP14-OE-J'),
  (N'COP-PT-015', N'NABH6-COP15-OE-A'),
  (N'COP-PT-015', N'NABH6-COP15-OE-B'),
  (N'COP-PT-015', N'NABH6-COP15-OE-C'),
  (N'COP-PT-015', N'NABH6-COP15-OE-D'),
  (N'COP-PT-016', N'NABH6-COP16-OE-A'),
  (N'COP-PT-016', N'NABH6-COP16-OE-B'),
  (N'COP-PT-016', N'NABH6-COP16-OE-C'),
  (N'COP-PT-016', N'NABH6-COP16-OE-D'),
  (N'COP-PT-016', N'NABH6-COP16-OE-E'),
  (N'COP-PT-017', N'NABH6-COP17-OE-A'),
  (N'COP-PT-017', N'NABH6-COP17-OE-B'),
  (N'COP-PT-017', N'NABH6-COP17-OE-C'),
  (N'COP-PT-017', N'NABH6-COP17-OE-D'),
  (N'COP-PT-018', N'NABH6-COP18-OE-A'),
  (N'COP-PT-018', N'NABH6-COP18-OE-B'),
  (N'COP-PT-018', N'NABH6-COP18-OE-C'),
  (N'COP-PT-018', N'NABH6-COP18-OE-D'),
  (N'COP-PT-018', N'NABH6-COP18-OE-E'),
  (N'COP-PT-018', N'NABH6-COP18-OE-F'),
  (N'COP-PT-018', N'NABH6-COP18-OE-G'),
  (N'COP-PT-019', N'NABH6-COP19-OE-A'),
  (N'COP-PT-019', N'NABH6-COP19-OE-B'),
  (N'COP-PT-019', N'NABH6-COP19-OE-C'),
  (N'COP-PT-019', N'NABH6-COP19-OE-D'),
  (N'COP-PT-019', N'NABH6-COP19-OE-E'),
  (N'COP-PT-020', N'NABH6-COP20-OE-A'),
  (N'COP-PT-020', N'NABH6-COP20-OE-B'),
  (N'COP-PT-020', N'NABH6-COP20-OE-C'),
  (N'COP-PT-020', N'NABH6-COP20-OE-D'),
  (N'COP-PT-020', N'NABH6-COP20-OE-E'),
  (N'FMS-PT-001', N'NABH6-FMS1-OE-A'),
  (N'FMS-PT-001', N'NABH6-FMS1-OE-B'),
  (N'FMS-PT-001', N'NABH6-FMS1-OE-C'),
  (N'FMS-PT-001', N'NABH6-FMS1-OE-D'),
  (N'FMS-PT-001', N'NABH6-FMS1-OE-E'),
  (N'FMS-PT-002', N'NABH6-FMS2-OE-A'),
  (N'FMS-PT-002', N'NABH6-FMS2-OE-B'),
  (N'FMS-PT-002', N'NABH6-FMS2-OE-C'),
  (N'FMS-PT-002', N'NABH6-FMS2-OE-D'),
  (N'FMS-PT-002', N'NABH6-FMS2-OE-E'),
  (N'FMS-PT-002', N'NABH6-FMS2-OE-F'),
  (N'FMS-PT-003', N'NABH6-FMS3-OE-A'),
  (N'FMS-PT-003', N'NABH6-FMS3-OE-B'),
  (N'FMS-PT-003', N'NABH6-FMS3-OE-C'),
  (N'FMS-PT-003', N'NABH6-FMS3-OE-D'),
  (N'FMS-PT-003', N'NABH6-FMS3-OE-E'),
  (N'FMS-PT-003', N'NABH6-FMS3-OE-F'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-A'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-B'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-C'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-D'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-E'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-F'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-G'),
  (N'FMS-PT-004', N'NABH6-FMS4-OE-H'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-A'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-B'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-C'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-D'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-E'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-F'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-G'),
  (N'FMS-PT-005', N'NABH6-FMS5-OE-H'),
  (N'FMS-PT-006', N'NABH6-FMS6-OE-A'),
  (N'FMS-PT-006', N'NABH6-FMS6-OE-B'),
  (N'FMS-PT-006', N'NABH6-FMS6-OE-C'),
  (N'FMS-PT-006', N'NABH6-FMS6-OE-D'),
  (N'FMS-PT-006', N'NABH6-FMS6-OE-E'),
  (N'FMS-PT-007', N'NABH6-FMS7-OE-A'),
  (N'FMS-PT-007', N'NABH6-FMS7-OE-B'),
  (N'FMS-PT-007', N'NABH6-FMS7-OE-C'),
  (N'FMS-PT-007', N'NABH6-FMS7-OE-D'),
  (N'FMS-PT-007', N'NABH6-FMS7-OE-E'),
  (N'HRM-PT-001', N'NABH6-HRM1-OE-A'),
  (N'HRM-PT-001', N'NABH6-HRM1-OE-B'),
  (N'HRM-PT-001', N'NABH6-HRM1-OE-C'),
  (N'HRM-PT-001', N'NABH6-HRM1-OE-D'),
  (N'HRM-PT-001', N'NABH6-HRM1-OE-E'),
  (N'HRM-PT-001', N'NABH6-HRM1-OE-F'),
  (N'HRM-PT-001', N'NABH6-HRM1-OE-G'),
  (N'HRM-PT-002', N'NABH6-HRM2-OE-A'),
  (N'HRM-PT-002', N'NABH6-HRM2-OE-B'),
  (N'HRM-PT-002', N'NABH6-HRM2-OE-C'),
  (N'HRM-PT-002', N'NABH6-HRM2-OE-D'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-A'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-B'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-C'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-D'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-E'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-F'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-G'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-H'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-I'),
  (N'HRM-PT-003', N'NABH6-HRM3-OE-J'),
  (N'HRM-PT-004', N'NABH6-HRM4-OE-A'),
  (N'HRM-PT-004', N'NABH6-HRM4-OE-B'),
  (N'HRM-PT-004', N'NABH6-HRM4-OE-C'),
  (N'HRM-PT-004', N'NABH6-HRM4-OE-D'),
  (N'HRM-PT-004', N'NABH6-HRM4-OE-E'),
  (N'HRM-PT-004', N'NABH6-HRM4-OE-F'),
  (N'HRM-PT-005', N'NABH6-HRM5-OE-A'),
  (N'HRM-PT-005', N'NABH6-HRM5-OE-B'),
  (N'HRM-PT-005', N'NABH6-HRM5-OE-C'),
  (N'HRM-PT-005', N'NABH6-HRM5-OE-D'),
  (N'HRM-PT-005', N'NABH6-HRM5-OE-E'),
  (N'HRM-PT-005', N'NABH6-HRM5-OE-F'),
  (N'HRM-PT-006', N'NABH6-HRM6-OE-A'),
  (N'HRM-PT-006', N'NABH6-HRM6-OE-B'),
  (N'HRM-PT-006', N'NABH6-HRM6-OE-C'),
  (N'HRM-PT-006', N'NABH6-HRM6-OE-D'),
  (N'HRM-PT-006', N'NABH6-HRM6-OE-E'),
  (N'HRM-PT-006', N'NABH6-HRM6-OE-F'),
  (N'HRM-PT-006', N'NABH6-HRM6-OE-G'),
  (N'HRM-PT-007', N'NABH6-HRM7-OE-A'),
  (N'HRM-PT-007', N'NABH6-HRM7-OE-B'),
  (N'HRM-PT-007', N'NABH6-HRM7-OE-C'),
  (N'HRM-PT-007', N'NABH6-HRM7-OE-D'),
  (N'HRM-PT-007', N'NABH6-HRM7-OE-E'),
  (N'HRM-PT-008', N'NABH6-HRM8-OE-A'),
  (N'HRM-PT-008', N'NABH6-HRM8-OE-B'),
  (N'HRM-PT-008', N'NABH6-HRM8-OE-C'),
  (N'HRM-PT-008', N'NABH6-HRM8-OE-D'),
  (N'HRM-PT-008', N'NABH6-HRM8-OE-E'),
  (N'HRM-PT-008', N'NABH6-HRM8-OE-F'),
  (N'HRM-PT-009', N'NABH6-HRM9-OE-A'),
  (N'HRM-PT-009', N'NABH6-HRM9-OE-B'),
  (N'HRM-PT-009', N'NABH6-HRM9-OE-C'),
  (N'HRM-PT-009', N'NABH6-HRM9-OE-D'),
  (N'HRM-PT-010', N'NABH6-HRM10-OE-A'),
  (N'HRM-PT-010', N'NABH6-HRM10-OE-B'),
  (N'HRM-PT-010', N'NABH6-HRM10-OE-C'),
  (N'HRM-PT-010', N'NABH6-HRM10-OE-D'),
  (N'HRM-PT-011', N'NABH6-HRM11-OE-A'),
  (N'HRM-PT-011', N'NABH6-HRM11-OE-B'),
  (N'HRM-PT-011', N'NABH6-HRM11-OE-C'),
  (N'HRM-PT-011', N'NABH6-HRM11-OE-D'),
  (N'HRM-PT-011', N'NABH6-HRM11-OE-E'),
  (N'HRM-PT-011', N'NABH6-HRM11-OE-F'),
  (N'HRM-PT-012', N'NABH6-HRM12-OE-A'),
  (N'HRM-PT-012', N'NABH6-HRM12-OE-B'),
  (N'HRM-PT-012', N'NABH6-HRM12-OE-C'),
  (N'HRM-PT-012', N'NABH6-HRM12-OE-D'),
  (N'HRM-PT-012', N'NABH6-HRM12-OE-E'),
  (N'HRM-PT-012', N'NABH6-HRM12-OE-F'),
  (N'HRM-PT-013', N'NABH6-HRM13-OE-A'),
  (N'HRM-PT-013', N'NABH6-HRM13-OE-B'),
  (N'HRM-PT-013', N'NABH6-HRM13-OE-C'),
  (N'HRM-PT-013', N'NABH6-HRM13-OE-D'),
  (N'HRM-PT-013', N'NABH6-HRM13-OE-E'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-A'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-B'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-C'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-D'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-E'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-F'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-G'),
  (N'IMS-PT-001', N'NABH6-IMS1-OE-H'),
  (N'IMS-PT-002', N'NABH6-IMS2-OE-A'),
  (N'IMS-PT-002', N'NABH6-IMS2-OE-B'),
  (N'IMS-PT-002', N'NABH6-IMS2-OE-C'),
  (N'IMS-PT-002', N'NABH6-IMS2-OE-D'),
  (N'IMS-PT-002', N'NABH6-IMS2-OE-E'),
  (N'IMS-PT-003', N'NABH6-IMS3-OE-A'),
  (N'IMS-PT-003', N'NABH6-IMS3-OE-B'),
  (N'IMS-PT-003', N'NABH6-IMS3-OE-C'),
  (N'IMS-PT-003', N'NABH6-IMS3-OE-D'),
  (N'IMS-PT-003', N'NABH6-IMS3-OE-E'),
  (N'IMS-PT-003', N'NABH6-IMS3-OE-F'),
  (N'IMS-PT-003', N'NABH6-IMS3-OE-G'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-A'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-B'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-C'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-D'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-E'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-F'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-G'),
  (N'IMS-PT-004', N'NABH6-IMS4-OE-H'),
  (N'IMS-PT-005', N'NABH6-IMS5-OE-A'),
  (N'IMS-PT-005', N'NABH6-IMS5-OE-B'),
  (N'IMS-PT-005', N'NABH6-IMS5-OE-C'),
  (N'IMS-PT-005', N'NABH6-IMS5-OE-D'),
  (N'IMS-PT-005', N'NABH6-IMS5-OE-E'),
  (N'IMS-PT-005', N'NABH6-IMS5-OE-F'),
  (N'IMS-PT-006', N'NABH6-IMS6-OE-A'),
  (N'IMS-PT-006', N'NABH6-IMS6-OE-B'),
  (N'IMS-PT-006', N'NABH6-IMS6-OE-C'),
  (N'IMS-PT-006', N'NABH6-IMS6-OE-D'),
  (N'IMS-PT-007', N'NABH6-IMS7-OE-A'),
  (N'IMS-PT-007', N'NABH6-IMS7-OE-B'),
  (N'IMS-PT-007', N'NABH6-IMS7-OE-C'),
  (N'IMS-PT-007', N'NABH6-IMS7-OE-D'),
  (N'IMS-PT-007', N'NABH6-IMS7-OE-E'),
  (N'IMS-PT-007', N'NABH6-IMS7-OE-F'),
  (N'IMS-PT-007', N'NABH6-IMS7-OE-G'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-A'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-B'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-C'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-D'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-E'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-F'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-G'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-H'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-I'),
  (N'IPC-PT-001', N'NABH6-IPC1-OE-J'),
  (N'IPC-PT-002', N'NABH6-IPC2-OE-A'),
  (N'IPC-PT-002', N'NABH6-IPC2-OE-B'),
  (N'IPC-PT-002', N'NABH6-IPC2-OE-C'),
  (N'IPC-PT-002', N'NABH6-IPC2-OE-D'),
  (N'IPC-PT-003', N'NABH6-IPC3-OE-A'),
  (N'IPC-PT-003', N'NABH6-IPC3-OE-B'),
  (N'IPC-PT-003', N'NABH6-IPC3-OE-C'),
  (N'IPC-PT-003', N'NABH6-IPC3-OE-D'),
  (N'IPC-PT-003', N'NABH6-IPC3-OE-E'),
  (N'IPC-PT-003', N'NABH6-IPC3-OE-F'),
  (N'IPC-PT-004', N'NABH6-IPC4-OE-A'),
  (N'IPC-PT-004', N'NABH6-IPC4-OE-B'),
  (N'IPC-PT-004', N'NABH6-IPC4-OE-C'),
  (N'IPC-PT-004', N'NABH6-IPC4-OE-D'),
  (N'IPC-PT-004', N'NABH6-IPC4-OE-E'),
  (N'IPC-PT-004', N'NABH6-IPC4-OE-F'),
  (N'IPC-PT-005', N'NABH6-IPC5-OE-A'),
  (N'IPC-PT-005', N'NABH6-IPC5-OE-B'),
  (N'IPC-PT-005', N'NABH6-IPC5-OE-C'),
  (N'IPC-PT-005', N'NABH6-IPC5-OE-D'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-A'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-B'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-C'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-D'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-E'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-F'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-G'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-H'),
  (N'IPC-PT-006', N'NABH6-IPC6-OE-I'),
  (N'IPC-PT-007', N'NABH6-IPC7-OE-A'),
  (N'IPC-PT-007', N'NABH6-IPC7-OE-B'),
  (N'IPC-PT-007', N'NABH6-IPC7-OE-C'),
  (N'IPC-PT-007', N'NABH6-IPC7-OE-D'),
  (N'IPC-PT-007', N'NABH6-IPC7-OE-E'),
  (N'IPC-PT-008', N'NABH6-IPC8-OE-A'),
  (N'IPC-PT-008', N'NABH6-IPC8-OE-B'),
  (N'IPC-PT-008', N'NABH6-IPC8-OE-C'),
  (N'IPC-PT-008', N'NABH6-IPC8-OE-D'),
  (N'IPC-PT-008', N'NABH6-IPC8-OE-E'),
  (N'MOM-PT-001', N'NABH6-MOM1-OE-A'),
  (N'MOM-PT-001', N'NABH6-MOM1-OE-B'),
  (N'MOM-PT-001', N'NABH6-MOM1-OE-C'),
  (N'MOM-PT-001', N'NABH6-MOM1-OE-D'),
  (N'MOM-PT-001', N'NABH6-MOM1-OE-E'),
  (N'MOM-PT-002', N'NABH6-MOM2-OE-A'),
  (N'MOM-PT-002', N'NABH6-MOM2-OE-B'),
  (N'MOM-PT-002', N'NABH6-MOM2-OE-C'),
  (N'MOM-PT-002', N'NABH6-MOM2-OE-D'),
  (N'MOM-PT-002', N'NABH6-MOM2-OE-E'),
  (N'MOM-PT-002', N'NABH6-MOM2-OE-F'),
  (N'MOM-PT-003', N'NABH6-MOM3-OE-A'),
  (N'MOM-PT-003', N'NABH6-MOM3-OE-B'),
  (N'MOM-PT-003', N'NABH6-MOM3-OE-C'),
  (N'MOM-PT-003', N'NABH6-MOM3-OE-D'),
  (N'MOM-PT-003', N'NABH6-MOM3-OE-E'),
  (N'MOM-PT-003', N'NABH6-MOM3-OE-F'),
  (N'MOM-PT-003', N'NABH6-MOM3-OE-G'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-A'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-B'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-C'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-D'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-E'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-F'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-G'),
  (N'MOM-PT-004', N'NABH6-MOM4-OE-H'),
  (N'MOM-PT-005', N'NABH6-MOM5-OE-A'),
  (N'MOM-PT-005', N'NABH6-MOM5-OE-B'),
  (N'MOM-PT-005', N'NABH6-MOM5-OE-C'),
  (N'MOM-PT-005', N'NABH6-MOM5-OE-D'),
  (N'MOM-PT-006', N'NABH6-MOM6-OE-A'),
  (N'MOM-PT-006', N'NABH6-MOM6-OE-B'),
  (N'MOM-PT-006', N'NABH6-MOM6-OE-C'),
  (N'MOM-PT-006', N'NABH6-MOM6-OE-D'),
  (N'MOM-PT-006', N'NABH6-MOM6-OE-E'),
  (N'MOM-PT-006', N'NABH6-MOM6-OE-F'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-A'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-B'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-C'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-D'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-E'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-F'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-G'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-H'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-I'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-J'),
  (N'MOM-PT-007', N'NABH6-MOM7-OE-K'),
  (N'MOM-PT-008', N'NABH6-MOM8-OE-A'),
  (N'MOM-PT-008', N'NABH6-MOM8-OE-B'),
  (N'MOM-PT-008', N'NABH6-MOM8-OE-C'),
  (N'MOM-PT-008', N'NABH6-MOM8-OE-D'),
  (N'MOM-PT-008', N'NABH6-MOM8-OE-E'),
  (N'MOM-PT-008', N'NABH6-MOM8-OE-F'),
  (N'MOM-PT-009', N'NABH6-MOM9-OE-A'),
  (N'MOM-PT-009', N'NABH6-MOM9-OE-B'),
  (N'MOM-PT-009', N'NABH6-MOM9-OE-C'),
  (N'MOM-PT-009', N'NABH6-MOM9-OE-D');
INSERT #psm(prac_code, src_id) VALUES
  (N'MOM-PT-009', N'NABH6-MOM9-OE-E'),
  (N'MOM-PT-010', N'NABH6-MOM10-OE-A'),
  (N'MOM-PT-010', N'NABH6-MOM10-OE-B'),
  (N'MOM-PT-010', N'NABH6-MOM10-OE-C'),
  (N'MOM-PT-010', N'NABH6-MOM10-OE-D'),
  (N'MOM-PT-010', N'NABH6-MOM10-OE-E'),
  (N'MOM-PT-011', N'NABH6-MOM11-OE-A'),
  (N'MOM-PT-011', N'NABH6-MOM11-OE-B'),
  (N'MOM-PT-011', N'NABH6-MOM11-OE-C'),
  (N'MOM-PT-011', N'NABH6-MOM11-OE-D'),
  (N'MOM-PT-011', N'NABH6-MOM11-OE-E'),
  (N'PRE-PT-001', N'NABH6-PRE1-OE-A'),
  (N'PRE-PT-001', N'NABH6-PRE1-OE-B'),
  (N'PRE-PT-001', N'NABH6-PRE1-OE-C'),
  (N'PRE-PT-001', N'NABH6-PRE1-OE-D'),
  (N'PRE-PT-001', N'NABH6-PRE1-OE-E'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-A'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-B'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-C'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-D'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-E'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-F'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-G'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-H'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-I'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-J'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-K'),
  (N'PRE-PT-002', N'NABH6-PRE2-OE-L'),
  (N'PRE-PT-003', N'NABH6-PRE3-OE-A'),
  (N'PRE-PT-003', N'NABH6-PRE3-OE-B'),
  (N'PRE-PT-003', N'NABH6-PRE3-OE-C'),
  (N'PRE-PT-003', N'NABH6-PRE3-OE-D'),
  (N'PRE-PT-003', N'NABH6-PRE3-OE-E'),
  (N'PRE-PT-004', N'NABH6-PRE4-OE-A'),
  (N'PRE-PT-004', N'NABH6-PRE4-OE-B'),
  (N'PRE-PT-004', N'NABH6-PRE4-OE-C'),
  (N'PRE-PT-004', N'NABH6-PRE4-OE-D'),
  (N'PRE-PT-004', N'NABH6-PRE4-OE-E'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-A'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-B'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-C'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-D'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-E'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-F'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-G'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-H'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-I'),
  (N'PRE-PT-005', N'NABH6-PRE5-OE-J'),
  (N'PRE-PT-006', N'NABH6-PRE6-OE-A'),
  (N'PRE-PT-006', N'NABH6-PRE6-OE-B'),
  (N'PRE-PT-006', N'NABH6-PRE6-OE-C'),
  (N'PRE-PT-006', N'NABH6-PRE6-OE-D'),
  (N'PRE-PT-007', N'NABH6-PRE7-OE-A'),
  (N'PRE-PT-007', N'NABH6-PRE7-OE-B'),
  (N'PRE-PT-007', N'NABH6-PRE7-OE-C'),
  (N'PRE-PT-007', N'NABH6-PRE7-OE-D'),
  (N'PRE-PT-007', N'NABH6-PRE7-OE-E'),
  (N'PRE-PT-007', N'NABH6-PRE7-OE-F'),
  (N'PRE-PT-008', N'NABH6-PRE8-OE-A'),
  (N'PRE-PT-008', N'NABH6-PRE8-OE-B'),
  (N'PRE-PT-008', N'NABH6-PRE8-OE-C'),
  (N'PRE-PT-008', N'NABH6-PRE8-OE-D'),
  (N'PRE-PT-008', N'NABH6-PRE8-OE-E'),
  (N'PSQ-PT-001', N'NABH6-PSQ1-OE-A'),
  (N'PSQ-PT-001', N'NABH6-PSQ1-OE-B'),
  (N'PSQ-PT-001', N'NABH6-PSQ1-OE-C'),
  (N'PSQ-PT-001', N'NABH6-PSQ1-OE-D'),
  (N'PSQ-PT-001', N'NABH6-PSQ1-OE-E'),
  (N'PSQ-PT-001', N'NABH6-PSQ1-OE-F'),
  (N'PSQ-PT-001', N'NABH6-PSQ1-OE-G'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-A'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-B'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-C'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-D'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-E'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-F'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-G'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-H'),
  (N'PSQ-PT-002', N'NABH6-PSQ2-OE-I'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-A'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-B'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-C'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-D'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-E'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-F'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-G'),
  (N'PSQ-PT-003', N'NABH6-PSQ3-OE-H'),
  (N'PSQ-PT-004', N'NABH6-PSQ4-OE-A'),
  (N'PSQ-PT-004', N'NABH6-PSQ4-OE-B'),
  (N'PSQ-PT-004', N'NABH6-PSQ4-OE-C'),
  (N'PSQ-PT-004', N'NABH6-PSQ4-OE-D'),
  (N'PSQ-PT-005', N'NABH6-PSQ5-OE-A'),
  (N'PSQ-PT-005', N'NABH6-PSQ5-OE-B'),
  (N'PSQ-PT-005', N'NABH6-PSQ5-OE-C'),
  (N'PSQ-PT-005', N'NABH6-PSQ5-OE-D'),
  (N'PSQ-PT-005', N'NABH6-PSQ5-OE-E'),
  (N'PSQ-PT-005', N'NABH6-PSQ5-OE-F'),
  (N'PSQ-PT-006', N'NABH6-PSQ6-OE-A'),
  (N'PSQ-PT-006', N'NABH6-PSQ6-OE-B'),
  (N'PSQ-PT-006', N'NABH6-PSQ6-OE-C'),
  (N'PSQ-PT-006', N'NABH6-PSQ6-OE-D'),
  (N'PSQ-PT-006', N'NABH6-PSQ6-OE-E'),
  (N'PSQ-PT-006', N'NABH6-PSQ6-OE-F'),
  (N'PSQ-PT-007', N'NABH6-PSQ7-OE-A'),
  (N'PSQ-PT-007', N'NABH6-PSQ7-OE-B'),
  (N'PSQ-PT-007', N'NABH6-PSQ7-OE-C'),
  (N'PSQ-PT-007', N'NABH6-PSQ7-OE-D'),
  (N'PSQ-PT-007', N'NABH6-PSQ7-OE-E'),
  (N'PSQ-PT-007', N'NABH6-PSQ7-OE-F'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-A'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-B'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-C'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-D'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-E'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-F'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-G'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-H'),
  (N'ROM-PT-001', N'NABH6-ROM1-OE-I'),
  (N'ROM-PT-002', N'NABH6-ROM2-OE-A'),
  (N'ROM-PT-002', N'NABH6-ROM2-OE-B'),
  (N'ROM-PT-002', N'NABH6-ROM2-OE-C'),
  (N'ROM-PT-002', N'NABH6-ROM2-OE-D'),
  (N'ROM-PT-003', N'NABH6-ROM3-OE-A'),
  (N'ROM-PT-003', N'NABH6-ROM3-OE-B'),
  (N'ROM-PT-003', N'NABH6-ROM3-OE-C'),
  (N'ROM-PT-003', N'NABH6-ROM3-OE-D'),
  (N'ROM-PT-003', N'NABH6-ROM3-OE-E'),
  (N'ROM-PT-003', N'NABH6-ROM3-OE-F'),
  (N'ROM-PT-003', N'NABH6-ROM3-OE-G'),
  (N'ROM-PT-004', N'NABH6-ROM4-OE-A'),
  (N'ROM-PT-004', N'NABH6-ROM4-OE-B'),
  (N'ROM-PT-004', N'NABH6-ROM4-OE-C'),
  (N'ROM-PT-004', N'NABH6-ROM4-OE-D'),
  (N'ROM-PT-004', N'NABH6-ROM4-OE-E'),
  (N'ROM-PT-005', N'NABH6-ROM5-OE-A'),
  (N'ROM-PT-005', N'NABH6-ROM5-OE-B'),
  (N'ROM-PT-005', N'NABH6-ROM5-OE-C'),
  (N'ROM-PT-005', N'NABH6-ROM5-OE-D'),
  (N'ROM-PT-005', N'NABH6-ROM5-OE-E'),
  (N'ROM-PT-005', N'NABH6-ROM5-OE-F'),
  (N'ROM-PT-006', N'NABH6-ROM6-OE-A'),
  (N'ROM-PT-006', N'NABH6-ROM6-OE-B'),
  (N'ROM-PT-006', N'NABH6-ROM6-OE-C'),
  (N'ROM-PT-006', N'NABH6-ROM6-OE-D'),
  (N'ROM-PT-006', N'NABH6-ROM6-OE-E'),
  (N'ROM-PT-006', N'NABH6-ROM6-OE-F');
INSERT #pom(prac_code, obl_code, src_id) VALUES
  (N'AAC-PT-001', N'AAC1-A', N'NABH6-AAC1-OE-A'),
  (N'AAC-PT-001', N'AAC1-B1', N'NABH6-AAC1-OE-B'),
  (N'AAC-PT-001', N'AAC1-B2', N'NABH6-AAC1-OE-B'),
  (N'AAC-PT-001', N'AAC1-B3', N'NABH6-AAC1-OE-B'),
  (N'AAC-PT-001', N'AAC1-B4', N'NABH6-AAC1-OE-B'),
  (N'AAC-PT-001', N'AAC1-C', N'NABH6-AAC1-OE-C'),
  (N'AAC-PT-001', N'AAC1-D', N'NABH6-AAC1-OE-D'),
  (N'AAC-PT-002', N'AAC2-A', N'NABH6-AAC2-OE-A'),
  (N'AAC-PT-002', N'AAC2-B', N'NABH6-AAC2-OE-B'),
  (N'AAC-PT-002', N'AAC2-C', N'NABH6-AAC2-OE-C'),
  (N'AAC-PT-002', N'AAC2-D', N'NABH6-AAC2-OE-D'),
  (N'AAC-PT-002', N'AAC2-E', N'NABH6-AAC2-OE-E'),
  (N'AAC-PT-003', N'AAC3-A', N'NABH6-AAC3-OE-A'),
  (N'AAC-PT-003', N'AAC3-B', N'NABH6-AAC3-OE-B'),
  (N'AAC-PT-003', N'AAC3-C', N'NABH6-AAC3-OE-C'),
  (N'AAC-PT-003', N'AAC3-D', N'NABH6-AAC3-OE-D'),
  (N'AAC-PT-004', N'AAC4-A', N'NABH6-AAC4-OE-A'),
  (N'AAC-PT-004', N'AAC4-B', N'NABH6-AAC4-OE-B'),
  (N'AAC-PT-004', N'AAC4-C', N'NABH6-AAC4-OE-C'),
  (N'AAC-PT-004', N'AAC4-D1', N'NABH6-AAC4-OE-D'),
  (N'AAC-PT-004', N'AAC4-D2', N'NABH6-AAC4-OE-D'),
  (N'AAC-PT-004', N'AAC4-D3', N'NABH6-AAC4-OE-D'),
  (N'AAC-PT-004', N'AAC4-D4', N'NABH6-AAC4-OE-D'),
  (N'AAC-PT-004', N'AAC4-E', N'NABH6-AAC4-OE-E'),
  (N'AAC-PT-004', N'AAC4-F', N'NABH6-AAC4-OE-F'),
  (N'AAC-PT-004', N'AAC4-G', N'NABH6-AAC4-OE-G'),
  (N'AAC-PT-005', N'AAC5-A1', N'NABH6-AAC5-OE-A'),
  (N'AAC-PT-005', N'AAC5-A2', N'NABH6-AAC5-OE-A'),
  (N'AAC-PT-005', N'AAC5-A3', N'NABH6-AAC5-OE-A'),
  (N'AAC-PT-005', N'AAC5-B', N'NABH6-AAC5-OE-B'),
  (N'AAC-PT-005', N'AAC5-C1', N'NABH6-AAC5-OE-C'),
  (N'AAC-PT-005', N'AAC5-C2', N'NABH6-AAC5-OE-C'),
  (N'AAC-PT-005', N'AAC5-D', N'NABH6-AAC5-OE-D'),
  (N'AAC-PT-005', N'AAC5-E1', N'NABH6-AAC5-OE-E'),
  (N'AAC-PT-005', N'AAC5-E2', N'NABH6-AAC5-OE-E'),
  (N'AAC-PT-005', N'AAC5-E3', N'NABH6-AAC5-OE-E'),
  (N'AAC-PT-006', N'AAC6-A', N'NABH6-AAC6-OE-A'),
  (N'AAC-PT-006', N'AAC6-B', N'NABH6-AAC6-OE-B'),
  (N'AAC-PT-006', N'AAC6-C', N'NABH6-AAC6-OE-C'),
  (N'AAC-PT-006', N'AAC6-D-1', N'NABH6-AAC6-OE-D'),
  (N'AAC-PT-006', N'AAC6-D-2', N'NABH6-AAC6-OE-D'),
  (N'AAC-PT-006', N'AAC6-D-3', N'NABH6-AAC6-OE-D'),
  (N'AAC-PT-006', N'AAC6-E-1', N'NABH6-AAC6-OE-E'),
  (N'AAC-PT-006', N'AAC6-E-2', N'NABH6-AAC6-OE-E'),
  (N'AAC-PT-006', N'AAC6-E-3', N'NABH6-AAC6-OE-E'),
  (N'AAC-PT-006', N'AAC6-F', N'NABH6-AAC6-OE-F'),
  (N'AAC-PT-006', N'AAC6-G', N'NABH6-AAC6-OE-G'),
  (N'AAC-PT-006', N'AAC6-H', N'NABH6-AAC6-OE-H'),
  (N'AAC-PT-006', N'AAC6-I', N'NABH6-AAC6-OE-I'),
  (N'AAC-PT-006', N'AAC6-J', N'NABH6-AAC6-OE-J'),
  (N'AAC-PT-006', N'AAC7-A', N'NABH6-AAC7-OE-A'),
  (N'AAC-PT-006', N'AAC7-B', N'NABH6-AAC7-OE-B'),
  (N'AAC-PT-006', N'AAC7-C', N'NABH6-AAC7-OE-C'),
  (N'AAC-PT-006', N'AAC7-D', N'NABH6-AAC7-OE-D'),
  (N'AAC-PT-006', N'AAC7-E', N'NABH6-AAC7-OE-E'),
  (N'AAC-PT-006', N'AAC7-F', N'NABH6-AAC7-OE-F'),
  (N'AAC-PT-006', N'AAC7-G', N'NABH6-AAC7-OE-G'),
  (N'AAC-PT-007', N'AAC7-A', N'NABH6-AAC7-OE-A'),
  (N'AAC-PT-007', N'AAC7-B', N'NABH6-AAC7-OE-B'),
  (N'AAC-PT-007', N'AAC7-C', N'NABH6-AAC7-OE-C'),
  (N'AAC-PT-007', N'AAC7-D', N'NABH6-AAC7-OE-D'),
  (N'AAC-PT-007', N'AAC7-E', N'NABH6-AAC7-OE-E'),
  (N'AAC-PT-007', N'AAC7-F', N'NABH6-AAC7-OE-F'),
  (N'AAC-PT-007', N'AAC7-G', N'NABH6-AAC7-OE-G'),
  (N'AAC-PT-008', N'AAC8-A', N'NABH6-AAC8-OE-A'),
  (N'AAC-PT-008', N'AAC8-B', N'NABH6-AAC8-OE-B'),
  (N'AAC-PT-008', N'AAC8-C-1', N'NABH6-AAC8-OE-C'),
  (N'AAC-PT-008', N'AAC8-C-2', N'NABH6-AAC8-OE-C'),
  (N'AAC-PT-008', N'AAC8-D-1', N'NABH6-AAC8-OE-D'),
  (N'AAC-PT-008', N'AAC8-D-2', N'NABH6-AAC8-OE-D'),
  (N'AAC-PT-008', N'AAC8-D-3', N'NABH6-AAC8-OE-D'),
  (N'AAC-PT-008', N'AAC8-E', N'NABH6-AAC8-OE-E'),
  (N'AAC-PT-008', N'AAC8-F', N'NABH6-AAC8-OE-F'),
  (N'AAC-PT-008', N'AAC8-G', N'NABH6-AAC8-OE-G'),
  (N'AAC-PT-008', N'AAC8-H', N'NABH6-AAC8-OE-H'),
  (N'AAC-PT-008', N'AAC8-I', N'NABH6-AAC8-OE-I'),
  (N'AAC-PT-009', N'AAC9-A', N'NABH6-AAC9-OE-A'),
  (N'AAC-PT-009', N'AAC9-B', N'NABH6-AAC9-OE-B'),
  (N'AAC-PT-009', N'AAC9-C', N'NABH6-AAC9-OE-C'),
  (N'AAC-PT-009', N'AAC9-D', N'NABH6-AAC9-OE-D'),
  (N'AAC-PT-009', N'AAC9-E', N'NABH6-AAC9-OE-E'),
  (N'AAC-PT-009', N'AAC9-F', N'NABH6-AAC9-OE-F'),
  (N'AAC-PT-009', N'AAC9-G', N'NABH6-AAC9-OE-G'),
  (N'AAC-PT-009', N'AAC9-H-1', N'NABH6-AAC9-OE-H'),
  (N'AAC-PT-009', N'AAC9-H-2', N'NABH6-AAC9-OE-H'),
  (N'AAC-PT-009', N'AAC9-I-1', N'NABH6-AAC9-OE-I'),
  (N'AAC-PT-009', N'AAC9-I-2', N'NABH6-AAC9-OE-I'),
  (N'AAC-PT-009', N'AAC9-J', N'NABH6-AAC9-OE-J'),
  (N'AAC-PT-009', N'AAC9-K', N'NABH6-AAC9-OE-K'),
  (N'AAC-PT-010', N'AAC10-A', N'NABH6-AAC10-OE-A'),
  (N'AAC-PT-010', N'AAC10-B', N'NABH6-AAC10-OE-B'),
  (N'AAC-PT-010', N'AAC10-C', N'NABH6-AAC10-OE-C'),
  (N'AAC-PT-010', N'AAC10-D', N'NABH6-AAC10-OE-D'),
  (N'AAC-PT-010', N'AAC10-E', N'NABH6-AAC10-OE-E'),
  (N'AAC-PT-010', N'AAC10-F', N'NABH6-AAC10-OE-F'),
  (N'AAC-PT-010', N'AAC10-G-1', N'NABH6-AAC10-OE-G'),
  (N'AAC-PT-010', N'AAC10-G-2', N'NABH6-AAC10-OE-G'),
  (N'AAC-PT-010', N'AAC10-H', N'NABH6-AAC10-OE-H'),
  (N'AAC-PT-011', N'AAC11-A', N'NABH6-AAC11-OE-A'),
  (N'AAC-PT-011', N'AAC11-B', N'NABH6-AAC11-OE-B'),
  (N'AAC-PT-011', N'AAC11-C-1', N'NABH6-AAC11-OE-C'),
  (N'AAC-PT-011', N'AAC11-C-2', N'NABH6-AAC11-OE-C'),
  (N'AAC-PT-011', N'AAC11-D', N'NABH6-AAC11-OE-D'),
  (N'AAC-PT-011', N'AAC11-E', N'NABH6-AAC11-OE-E'),
  (N'AAC-PT-012', N'AAC12-A', N'NABH6-AAC12-OE-A'),
  (N'AAC-PT-012', N'AAC12-B', N'NABH6-AAC12-OE-B'),
  (N'AAC-PT-012', N'AAC12-C', N'NABH6-AAC12-OE-C'),
  (N'AAC-PT-012', N'AAC12-D', N'NABH6-AAC12-OE-D'),
  (N'AAC-PT-012', N'AAC12-E', N'NABH6-AAC12-OE-E'),
  (N'AAC-PT-012', N'AAC12-F', N'NABH6-AAC12-OE-F'),
  (N'AAC-PT-012', N'AAC12-G-1', N'NABH6-AAC12-OE-G'),
  (N'AAC-PT-012', N'AAC12-G-2', N'NABH6-AAC12-OE-G'),
  (N'AAC-PT-012', N'AAC12-G-3', N'NABH6-AAC12-OE-G'),
  (N'AAC-PT-013', N'AAC13-A', N'NABH6-AAC13-OE-A'),
  (N'AAC-PT-013', N'AAC13-B', N'NABH6-AAC13-OE-B'),
  (N'AAC-PT-013', N'AAC13-C-1', N'NABH6-AAC13-OE-C'),
  (N'AAC-PT-013', N'AAC13-C-2', N'NABH6-AAC13-OE-C'),
  (N'AAC-PT-013', N'AAC13-C-3', N'NABH6-AAC13-OE-C'),
  (N'AAC-PT-013', N'AAC13-D', N'NABH6-AAC13-OE-D'),
  (N'AAC-PT-013', N'AAC13-E', N'NABH6-AAC13-OE-E'),
  (N'COP-PT-001', N'COP1-A', N'NABH6-COP1-OE-A'),
  (N'COP-PT-001', N'COP1-B', N'NABH6-COP1-OE-B'),
  (N'COP-PT-001', N'COP1-C', N'NABH6-COP1-OE-C'),
  (N'COP-PT-001', N'COP1-D-1', N'NABH6-COP1-OE-D'),
  (N'COP-PT-001', N'COP1-D-2', N'NABH6-COP1-OE-D'),
  (N'COP-PT-001', N'COP1-D-3', N'NABH6-COP1-OE-D'),
  (N'COP-PT-001', N'COP1-E-1', N'NABH6-COP1-OE-E'),
  (N'COP-PT-001', N'COP1-E-2', N'NABH6-COP1-OE-E'),
  (N'COP-PT-001', N'COP1-F', N'NABH6-COP1-OE-F'),
  (N'COP-PT-002', N'COP2-A', N'NABH6-COP2-OE-A'),
  (N'COP-PT-002', N'COP2-B-1', N'NABH6-COP2-OE-B'),
  (N'COP-PT-002', N'COP2-B-2', N'NABH6-COP2-OE-B'),
  (N'COP-PT-002', N'COP2-C', N'NABH6-COP2-OE-C'),
  (N'COP-PT-002', N'COP2-D', N'NABH6-COP2-OE-D'),
  (N'COP-PT-002', N'COP2-E', N'NABH6-COP2-OE-E'),
  (N'COP-PT-002', N'COP2-F-1', N'NABH6-COP2-OE-F'),
  (N'COP-PT-002', N'COP2-F-2', N'NABH6-COP2-OE-F'),
  (N'COP-PT-002', N'COP2-F-3', N'NABH6-COP2-OE-F'),
  (N'COP-PT-002', N'COP2-G', N'NABH6-COP2-OE-G'),
  (N'COP-PT-002', N'COP2-H', N'NABH6-COP2-OE-H'),
  (N'COP-PT-002', N'COP2-I-1', N'NABH6-COP2-OE-I'),
  (N'COP-PT-002', N'COP2-I-2', N'NABH6-COP2-OE-I'),
  (N'COP-PT-003', N'COP3-A', N'NABH6-COP3-OE-A'),
  (N'COP-PT-003', N'COP3-B', N'NABH6-COP3-OE-B'),
  (N'COP-PT-003', N'COP3-C', N'NABH6-COP3-OE-C'),
  (N'COP-PT-003', N'COP3-D', N'NABH6-COP3-OE-D'),
  (N'COP-PT-003', N'COP3-E-1', N'NABH6-COP3-OE-E'),
  (N'COP-PT-003', N'COP3-E-2', N'NABH6-COP3-OE-E'),
  (N'COP-PT-003', N'COP3-E-3', N'NABH6-COP3-OE-E'),
  (N'COP-PT-003', N'COP3-F', N'NABH6-COP3-OE-F'),
  (N'COP-PT-003', N'COP3-G', N'NABH6-COP3-OE-G'),
  (N'COP-PT-004', N'COP4-A', N'NABH6-COP4-OE-A'),
  (N'COP-PT-004', N'COP4-B', N'NABH6-COP4-OE-B'),
  (N'COP-PT-004', N'COP4-C', N'NABH6-COP4-OE-C'),
  (N'COP-PT-004', N'COP4-D', N'NABH6-COP4-OE-D'),
  (N'COP-PT-005', N'COP5-A', N'NABH6-COP5-OE-A'),
  (N'COP-PT-005', N'COP5-A-2', N'NABH6-COP5-OE-A'),
  (N'COP-PT-005', N'COP5-B', N'NABH6-COP5-OE-B'),
  (N'COP-PT-005', N'COP5-C', N'NABH6-COP5-OE-C'),
  (N'COP-PT-005', N'COP5-C-2', N'NABH6-COP5-OE-C'),
  (N'COP-PT-005', N'COP5-D', N'NABH6-COP5-OE-D'),
  (N'COP-PT-005', N'COP5-E', N'NABH6-COP5-OE-E'),
  (N'COP-PT-005', N'COP5-F', N'NABH6-COP5-OE-F'),
  (N'COP-PT-006', N'COP6-A', N'NABH6-COP6-OE-A'),
  (N'COP-PT-006', N'COP6-B', N'NABH6-COP6-OE-B'),
  (N'COP-PT-006', N'COP6-C', N'NABH6-COP6-OE-C'),
  (N'COP-PT-006', N'COP6-D-1', N'NABH6-COP6-OE-D'),
  (N'COP-PT-006', N'COP6-D-2', N'NABH6-COP6-OE-D'),
  (N'COP-PT-006', N'COP6-E-1', N'NABH6-COP6-OE-E'),
  (N'COP-PT-006', N'COP6-E-2', N'NABH6-COP6-OE-E'),
  (N'COP-PT-006', N'COP6-F', N'NABH6-COP6-OE-F'),
  (N'COP-PT-007', N'COP7-A', N'NABH6-COP7-OE-A'),
  (N'COP-PT-007', N'COP7-B-1', N'NABH6-COP7-OE-B'),
  (N'COP-PT-007', N'COP7-B-2', N'NABH6-COP7-OE-B'),
  (N'COP-PT-007', N'COP7-C-1', N'NABH6-COP7-OE-C'),
  (N'COP-PT-007', N'COP7-C-2', N'NABH6-COP7-OE-C'),
  (N'COP-PT-007', N'COP7-C-3', N'NABH6-COP7-OE-C'),
  (N'COP-PT-007', N'COP7-C-4', N'NABH6-COP7-OE-C'),
  (N'COP-PT-007', N'COP7-D-1', N'NABH6-COP7-OE-D'),
  (N'COP-PT-007', N'COP7-D-2', N'NABH6-COP7-OE-D'),
  (N'COP-PT-007', N'COP7-D-3', N'NABH6-COP7-OE-D'),
  (N'COP-PT-007', N'COP7-E', N'NABH6-COP7-OE-E'),
  (N'COP-PT-007', N'COP7-F-1', N'NABH6-COP7-OE-F'),
  (N'COP-PT-007', N'COP7-F-2', N'NABH6-COP7-OE-F'),
  (N'COP-PT-007', N'COP7-G', N'NABH6-COP7-OE-G'),
  (N'COP-PT-008', N'COP8-A', N'NABH6-COP8-OE-A'),
  (N'COP-PT-008', N'COP8-B-1', N'NABH6-COP8-OE-B'),
  (N'COP-PT-008', N'COP8-B-2', N'NABH6-COP8-OE-B'),
  (N'COP-PT-008', N'COP8-C', N'NABH6-COP8-OE-C'),
  (N'COP-PT-008', N'COP8-D-1', N'NABH6-COP8-OE-D'),
  (N'COP-PT-008', N'COP8-D-2', N'NABH6-COP8-OE-D'),
  (N'COP-PT-008', N'COP8-E-1', N'NABH6-COP8-OE-E'),
  (N'COP-PT-008', N'COP8-E-2', N'NABH6-COP8-OE-E'),
  (N'COP-PT-008', N'COP8-F-1', N'NABH6-COP8-OE-F'),
  (N'COP-PT-008', N'COP8-F-2', N'NABH6-COP8-OE-F'),
  (N'COP-PT-008', N'COP8-F-3', N'NABH6-COP8-OE-F'),
  (N'COP-PT-008', N'COP8-G', N'NABH6-COP8-OE-G'),
  (N'COP-PT-009', N'COP9-A', N'NABH6-COP9-OE-A'),
  (N'COP-PT-009', N'COP9-B-1', N'NABH6-COP9-OE-B'),
  (N'COP-PT-009', N'COP9-B-2', N'NABH6-COP9-OE-B'),
  (N'COP-PT-009', N'COP9-B-3', N'NABH6-COP9-OE-B'),
  (N'COP-PT-009', N'COP9-B-4', N'NABH6-COP9-OE-B'),
  (N'COP-PT-009', N'COP9-C-1', N'NABH6-COP9-OE-C'),
  (N'COP-PT-009', N'COP9-C-2', N'NABH6-COP9-OE-C'),
  (N'COP-PT-009', N'COP9-D', N'NABH6-COP9-OE-D'),
  (N'COP-PT-009', N'COP9-E', N'NABH6-COP9-OE-E'),
  (N'COP-PT-009', N'COP9-F', N'NABH6-COP9-OE-F'),
  (N'COP-PT-009', N'COP9-G', N'NABH6-COP9-OE-G'),
  (N'COP-PT-010', N'COP10-A-B2', N'NABH6-COP10-OE-A'),
  (N'COP-PT-010', N'COP10-B-B2', N'NABH6-COP10-OE-B'),
  (N'COP-PT-010', N'COP10-C-B2', N'NABH6-COP10-OE-C'),
  (N'COP-PT-010', N'COP10-D-B2', N'NABH6-COP10-OE-D'),
  (N'COP-PT-010', N'COP10-E-B2', N'NABH6-COP10-OE-E'),
  (N'COP-PT-010', N'COP10-F-B2', N'NABH6-COP10-OE-F'),
  (N'COP-PT-010', N'COP10-G-B2', N'NABH6-COP10-OE-G'),
  (N'COP-PT-010', N'COP10-H-B2', N'NABH6-COP10-OE-H'),
  (N'COP-PT-010', N'COP10-I-B2', N'NABH6-COP10-OE-I'),
  (N'COP-PT-010', N'COP10-J-B2', N'NABH6-COP10-OE-J'),
  (N'COP-PT-010', N'COP10-K-B2', N'NABH6-COP10-OE-K'),
  (N'COP-PT-011', N'COP11-A-B2', N'NABH6-COP11-OE-A'),
  (N'COP-PT-011', N'COP11-B-B2', N'NABH6-COP11-OE-B'),
  (N'COP-PT-011', N'COP11-C-B2', N'NABH6-COP11-OE-C'),
  (N'COP-PT-011', N'COP11-D-B2', N'NABH6-COP11-OE-D'),
  (N'COP-PT-011', N'COP11-E-B2', N'NABH6-COP11-OE-E'),
  (N'COP-PT-011', N'COP11-F-B2', N'NABH6-COP11-OE-F'),
  (N'COP-PT-011', N'COP11-G-B2', N'NABH6-COP11-OE-G'),
  (N'COP-PT-011', N'COP11-H-B2', N'NABH6-COP11-OE-H'),
  (N'COP-PT-012', N'COP12-A-B2', N'NABH6-COP12-OE-A'),
  (N'COP-PT-012', N'COP12-B-B2', N'NABH6-COP12-OE-B'),
  (N'COP-PT-012', N'COP12-C-B2', N'NABH6-COP12-OE-C'),
  (N'COP-PT-012', N'COP12-C2-B2', N'NABH6-COP12-OE-C'),
  (N'COP-PT-012', N'COP12-D-B2', N'NABH6-COP12-OE-D'),
  (N'COP-PT-012', N'COP12-E-B2', N'NABH6-COP12-OE-E'),
  (N'COP-PT-012', N'COP12-F-B2', N'NABH6-COP12-OE-F'),
  (N'COP-PT-012', N'COP12-G-B2', N'NABH6-COP12-OE-G'),
  (N'COP-PT-012', N'COP12-H-B2', N'NABH6-COP12-OE-H'),
  (N'COP-PT-012', N'COP12-H2-B2', N'NABH6-COP12-OE-H'),
  (N'COP-PT-013', N'COP13-A-B2', N'NABH6-COP13-OE-A'),
  (N'COP-PT-013', N'COP13-B-B2', N'NABH6-COP13-OE-B'),
  (N'COP-PT-013', N'COP13-C-B2', N'NABH6-COP13-OE-C'),
  (N'COP-PT-013', N'COP13-D-B2', N'NABH6-COP13-OE-D'),
  (N'COP-PT-013', N'COP13-E-B2', N'NABH6-COP13-OE-E'),
  (N'COP-PT-013', N'COP13-F-B2', N'NABH6-COP13-OE-F'),
  (N'COP-PT-013', N'COP13-G-B2', N'NABH6-COP13-OE-G'),
  (N'COP-PT-013', N'COP13-H-B2', N'NABH6-COP13-OE-H'),
  (N'COP-PT-013', N'COP13-I-B2', N'NABH6-COP13-OE-I'),
  (N'COP-PT-013', N'COP13-J-B2', N'NABH6-COP13-OE-J'),
  (N'COP-PT-014', N'COP14-A-B2', N'NABH6-COP14-OE-A'),
  (N'COP-PT-014', N'COP14-B-B2', N'NABH6-COP14-OE-B'),
  (N'COP-PT-014', N'COP14-C-B2', N'NABH6-COP14-OE-C'),
  (N'COP-PT-014', N'COP14-D-B2', N'NABH6-COP14-OE-D'),
  (N'COP-PT-014', N'COP14-E-B2', N'NABH6-COP14-OE-E'),
  (N'COP-PT-014', N'COP14-F-B2', N'NABH6-COP14-OE-F'),
  (N'COP-PT-014', N'COP14-G-B2', N'NABH6-COP14-OE-G'),
  (N'COP-PT-014', N'COP14-H-B2', N'NABH6-COP14-OE-H'),
  (N'COP-PT-014', N'COP14-H2-B2', N'NABH6-COP14-OE-H'),
  (N'COP-PT-014', N'COP14-H3-B2', N'NABH6-COP14-OE-H'),
  (N'COP-PT-014', N'COP14-H4-B2', N'NABH6-COP14-OE-H'),
  (N'COP-PT-014', N'COP14-I-B2', N'NABH6-COP14-OE-I'),
  (N'COP-PT-014', N'COP14-J-B2', N'NABH6-COP14-OE-J'),
  (N'COP-PT-015', N'COP15-A-B2', N'NABH6-COP15-OE-A'),
  (N'COP-PT-015', N'COP15-B-B2', N'NABH6-COP15-OE-B'),
  (N'COP-PT-015', N'COP15-C-B2', N'NABH6-COP15-OE-C'),
  (N'COP-PT-015', N'COP15-D-B2', N'NABH6-COP15-OE-D'),
  (N'COP-PT-016', N'COP16-A-B2', N'NABH6-COP16-OE-A'),
  (N'COP-PT-016', N'COP16-B-B2', N'NABH6-COP16-OE-B'),
  (N'COP-PT-016', N'COP16-C-B2', N'NABH6-COP16-OE-C'),
  (N'COP-PT-016', N'COP16-D-B2', N'NABH6-COP16-OE-D'),
  (N'COP-PT-016', N'COP16-E-B2', N'NABH6-COP16-OE-E'),
  (N'COP-PT-017', N'COP17-A-B2', N'NABH6-COP17-OE-A'),
  (N'COP-PT-017', N'COP17-B-B2', N'NABH6-COP17-OE-B'),
  (N'COP-PT-017', N'COP17-C-B2', N'NABH6-COP17-OE-C'),
  (N'COP-PT-017', N'COP17-D-B2', N'NABH6-COP17-OE-D'),
  (N'COP-PT-018', N'COP18-A-B2', N'NABH6-COP18-OE-A'),
  (N'COP-PT-018', N'COP18-B-B2', N'NABH6-COP18-OE-B'),
  (N'COP-PT-018', N'COP18-C-B2', N'NABH6-COP18-OE-C'),
  (N'COP-PT-018', N'COP18-D-B2', N'NABH6-COP18-OE-D'),
  (N'COP-PT-018', N'COP18-D2-B2', N'NABH6-COP18-OE-D'),
  (N'COP-PT-018', N'COP18-E-B2', N'NABH6-COP18-OE-E'),
  (N'COP-PT-018', N'COP18-F-B2', N'NABH6-COP18-OE-F'),
  (N'COP-PT-018', N'COP18-G-B2', N'NABH6-COP18-OE-G'),
  (N'COP-PT-019', N'COP19-A-B2', N'NABH6-COP19-OE-A'),
  (N'COP-PT-019', N'COP19-B-B2', N'NABH6-COP19-OE-B'),
  (N'COP-PT-019', N'COP19-C-B2', N'NABH6-COP19-OE-C'),
  (N'COP-PT-019', N'COP19-D-B2', N'NABH6-COP19-OE-D'),
  (N'COP-PT-019', N'COP19-E-B2', N'NABH6-COP19-OE-E'),
  (N'COP-PT-020', N'COP20-A-B2', N'NABH6-COP20-OE-A'),
  (N'COP-PT-020', N'COP20-B-B2', N'NABH6-COP20-OE-B'),
  (N'COP-PT-020', N'COP20-C-B2', N'NABH6-COP20-OE-C'),
  (N'COP-PT-020', N'COP20-D-B2', N'NABH6-COP20-OE-D'),
  (N'COP-PT-020', N'COP20-E-B2', N'NABH6-COP20-OE-E'),
  (N'FMS-PT-001', N'FMS1-A', N'NABH6-FMS1-OE-A'),
  (N'FMS-PT-001', N'FMS1-B', N'NABH6-FMS1-OE-B'),
  (N'FMS-PT-001', N'FMS1-C', N'NABH6-FMS1-OE-C'),
  (N'FMS-PT-001', N'FMS1-D', N'NABH6-FMS1-OE-D'),
  (N'FMS-PT-001', N'FMS1-E', N'NABH6-FMS1-OE-E'),
  (N'FMS-PT-002', N'FMS2-A', N'NABH6-FMS2-OE-A'),
  (N'FMS-PT-002', N'FMS2-B', N'NABH6-FMS2-OE-B'),
  (N'FMS-PT-002', N'FMS2-C', N'NABH6-FMS2-OE-C'),
  (N'FMS-PT-002', N'FMS2-D', N'NABH6-FMS2-OE-D'),
  (N'FMS-PT-002', N'FMS2-E', N'NABH6-FMS2-OE-E'),
  (N'FMS-PT-002', N'FMS2-F', N'NABH6-FMS2-OE-F'),
  (N'FMS-PT-003', N'FMS3-A', N'NABH6-FMS3-OE-A'),
  (N'FMS-PT-003', N'FMS3-B', N'NABH6-FMS3-OE-B'),
  (N'FMS-PT-003', N'FMS3-C', N'NABH6-FMS3-OE-C'),
  (N'FMS-PT-003', N'FMS3-D', N'NABH6-FMS3-OE-D'),
  (N'FMS-PT-003', N'FMS3-E', N'NABH6-FMS3-OE-E'),
  (N'FMS-PT-003', N'FMS3-F', N'NABH6-FMS3-OE-F'),
  (N'FMS-PT-004', N'FMS4-A', N'NABH6-FMS4-OE-A'),
  (N'FMS-PT-004', N'FMS4-B', N'NABH6-FMS4-OE-B'),
  (N'FMS-PT-004', N'FMS4-C', N'NABH6-FMS4-OE-C'),
  (N'FMS-PT-004', N'FMS4-D', N'NABH6-FMS4-OE-D'),
  (N'FMS-PT-004', N'FMS4-E', N'NABH6-FMS4-OE-E'),
  (N'FMS-PT-004', N'FMS4-F', N'NABH6-FMS4-OE-F'),
  (N'FMS-PT-004', N'FMS4-G', N'NABH6-FMS4-OE-G'),
  (N'FMS-PT-004', N'FMS4-H', N'NABH6-FMS4-OE-H'),
  (N'FMS-PT-005', N'FMS5-A', N'NABH6-FMS5-OE-A'),
  (N'FMS-PT-005', N'FMS5-B', N'NABH6-FMS5-OE-B'),
  (N'FMS-PT-005', N'FMS5-C', N'NABH6-FMS5-OE-C'),
  (N'FMS-PT-005', N'FMS5-D', N'NABH6-FMS5-OE-D'),
  (N'FMS-PT-005', N'FMS5-E', N'NABH6-FMS5-OE-E'),
  (N'FMS-PT-005', N'FMS5-F', N'NABH6-FMS5-OE-F'),
  (N'FMS-PT-005', N'FMS5-G', N'NABH6-FMS5-OE-G'),
  (N'FMS-PT-005', N'FMS5-H', N'NABH6-FMS5-OE-H'),
  (N'FMS-PT-006', N'FMS6-A', N'NABH6-FMS6-OE-A'),
  (N'FMS-PT-006', N'FMS6-B', N'NABH6-FMS6-OE-B'),
  (N'FMS-PT-006', N'FMS6-C', N'NABH6-FMS6-OE-C'),
  (N'FMS-PT-006', N'FMS6-D', N'NABH6-FMS6-OE-D'),
  (N'FMS-PT-006', N'FMS6-E', N'NABH6-FMS6-OE-E'),
  (N'FMS-PT-007', N'FMS7-A', N'NABH6-FMS7-OE-A'),
  (N'FMS-PT-007', N'FMS7-B', N'NABH6-FMS7-OE-B'),
  (N'FMS-PT-007', N'FMS7-C', N'NABH6-FMS7-OE-C'),
  (N'FMS-PT-007', N'FMS7-D', N'NABH6-FMS7-OE-D'),
  (N'FMS-PT-007', N'FMS7-E', N'NABH6-FMS7-OE-E'),
  (N'HRM-PT-001', N'HRM1-A', N'NABH6-HRM1-OE-A'),
  (N'HRM-PT-001', N'HRM1-B', N'NABH6-HRM1-OE-B'),
  (N'HRM-PT-001', N'HRM1-C', N'NABH6-HRM1-OE-C'),
  (N'HRM-PT-001', N'HRM1-D', N'NABH6-HRM1-OE-D'),
  (N'HRM-PT-001', N'HRM1-E', N'NABH6-HRM1-OE-E'),
  (N'HRM-PT-001', N'HRM1-F', N'NABH6-HRM1-OE-F'),
  (N'HRM-PT-001', N'HRM1-G', N'NABH6-HRM1-OE-G'),
  (N'HRM-PT-002', N'HRM2-A', N'NABH6-HRM2-OE-A'),
  (N'HRM-PT-002', N'HRM2-B', N'NABH6-HRM2-OE-B'),
  (N'HRM-PT-002', N'HRM2-C', N'NABH6-HRM2-OE-C'),
  (N'HRM-PT-002', N'HRM2-D', N'NABH6-HRM2-OE-D'),
  (N'HRM-PT-003', N'HRM3-A', N'NABH6-HRM3-OE-A'),
  (N'HRM-PT-003', N'HRM3-B', N'NABH6-HRM3-OE-B'),
  (N'HRM-PT-003', N'HRM3-C', N'NABH6-HRM3-OE-C'),
  (N'HRM-PT-003', N'HRM3-D', N'NABH6-HRM3-OE-D'),
  (N'HRM-PT-003', N'HRM3-E', N'NABH6-HRM3-OE-E'),
  (N'HRM-PT-003', N'HRM3-F', N'NABH6-HRM3-OE-F'),
  (N'HRM-PT-003', N'HRM3-G', N'NABH6-HRM3-OE-G'),
  (N'HRM-PT-003', N'HRM3-H', N'NABH6-HRM3-OE-H'),
  (N'HRM-PT-003', N'HRM3-I', N'NABH6-HRM3-OE-I'),
  (N'HRM-PT-003', N'HRM3-J', N'NABH6-HRM3-OE-J'),
  (N'HRM-PT-004', N'HRM4-A', N'NABH6-HRM4-OE-A'),
  (N'HRM-PT-004', N'HRM4-B', N'NABH6-HRM4-OE-B'),
  (N'HRM-PT-004', N'HRM4-C', N'NABH6-HRM4-OE-C'),
  (N'HRM-PT-004', N'HRM4-D', N'NABH6-HRM4-OE-D'),
  (N'HRM-PT-004', N'HRM4-E', N'NABH6-HRM4-OE-E'),
  (N'HRM-PT-004', N'HRM4-F', N'NABH6-HRM4-OE-F'),
  (N'HRM-PT-005', N'HRM5-A', N'NABH6-HRM5-OE-A'),
  (N'HRM-PT-005', N'HRM5-B', N'NABH6-HRM5-OE-B'),
  (N'HRM-PT-005', N'HRM5-C', N'NABH6-HRM5-OE-C'),
  (N'HRM-PT-005', N'HRM5-D', N'NABH6-HRM5-OE-D'),
  (N'HRM-PT-005', N'HRM5-E', N'NABH6-HRM5-OE-E'),
  (N'HRM-PT-005', N'HRM5-F', N'NABH6-HRM5-OE-F'),
  (N'HRM-PT-006', N'HRM6-A', N'NABH6-HRM6-OE-A'),
  (N'HRM-PT-006', N'HRM6-B', N'NABH6-HRM6-OE-B'),
  (N'HRM-PT-006', N'HRM6-C', N'NABH6-HRM6-OE-C'),
  (N'HRM-PT-006', N'HRM6-D', N'NABH6-HRM6-OE-D'),
  (N'HRM-PT-006', N'HRM6-E', N'NABH6-HRM6-OE-E'),
  (N'HRM-PT-006', N'HRM6-F', N'NABH6-HRM6-OE-F'),
  (N'HRM-PT-006', N'HRM6-G', N'NABH6-HRM6-OE-G'),
  (N'HRM-PT-007', N'HRM7-A', N'NABH6-HRM7-OE-A'),
  (N'HRM-PT-007', N'HRM7-B', N'NABH6-HRM7-OE-B'),
  (N'HRM-PT-007', N'HRM7-C', N'NABH6-HRM7-OE-C'),
  (N'HRM-PT-007', N'HRM7-D', N'NABH6-HRM7-OE-D'),
  (N'HRM-PT-007', N'HRM7-E', N'NABH6-HRM7-OE-E'),
  (N'HRM-PT-008', N'HRM8-A', N'NABH6-HRM8-OE-A'),
  (N'HRM-PT-008', N'HRM8-B', N'NABH6-HRM8-OE-B'),
  (N'HRM-PT-008', N'HRM8-C', N'NABH6-HRM8-OE-C'),
  (N'HRM-PT-008', N'HRM8-D', N'NABH6-HRM8-OE-D'),
  (N'HRM-PT-008', N'HRM8-E', N'NABH6-HRM8-OE-E'),
  (N'HRM-PT-008', N'HRM8-F', N'NABH6-HRM8-OE-F'),
  (N'HRM-PT-009', N'HRM9-A', N'NABH6-HRM9-OE-A'),
  (N'HRM-PT-009', N'HRM9-B', N'NABH6-HRM9-OE-B'),
  (N'HRM-PT-009', N'HRM9-C', N'NABH6-HRM9-OE-C'),
  (N'HRM-PT-009', N'HRM9-D', N'NABH6-HRM9-OE-D'),
  (N'HRM-PT-010', N'HRM10-A', N'NABH6-HRM10-OE-A'),
  (N'HRM-PT-010', N'HRM10-B', N'NABH6-HRM10-OE-B'),
  (N'HRM-PT-010', N'HRM10-C', N'NABH6-HRM10-OE-C'),
  (N'HRM-PT-010', N'HRM10-D', N'NABH6-HRM10-OE-D'),
  (N'HRM-PT-011', N'HRM11-A', N'NABH6-HRM11-OE-A'),
  (N'HRM-PT-011', N'HRM11-B', N'NABH6-HRM11-OE-B'),
  (N'HRM-PT-011', N'HRM11-C', N'NABH6-HRM11-OE-C'),
  (N'HRM-PT-011', N'HRM11-D', N'NABH6-HRM11-OE-D'),
  (N'HRM-PT-011', N'HRM11-E', N'NABH6-HRM11-OE-E'),
  (N'HRM-PT-011', N'HRM11-F', N'NABH6-HRM11-OE-F'),
  (N'HRM-PT-012', N'HRM12-A', N'NABH6-HRM12-OE-A'),
  (N'HRM-PT-012', N'HRM12-B', N'NABH6-HRM12-OE-B'),
  (N'HRM-PT-012', N'HRM12-C', N'NABH6-HRM12-OE-C'),
  (N'HRM-PT-012', N'HRM12-D', N'NABH6-HRM12-OE-D'),
  (N'HRM-PT-012', N'HRM12-E', N'NABH6-HRM12-OE-E'),
  (N'HRM-PT-012', N'HRM12-F', N'NABH6-HRM12-OE-F'),
  (N'HRM-PT-013', N'HRM13-A', N'NABH6-HRM13-OE-A'),
  (N'HRM-PT-013', N'HRM13-B', N'NABH6-HRM13-OE-B'),
  (N'HRM-PT-013', N'HRM13-C', N'NABH6-HRM13-OE-C'),
  (N'HRM-PT-013', N'HRM13-D', N'NABH6-HRM13-OE-D'),
  (N'HRM-PT-013', N'HRM13-E', N'NABH6-HRM13-OE-E'),
  (N'IMS-PT-001', N'IMS1-A', N'NABH6-IMS1-OE-A'),
  (N'IMS-PT-001', N'IMS1-B', N'NABH6-IMS1-OE-B'),
  (N'IMS-PT-001', N'IMS1-C', N'NABH6-IMS1-OE-C'),
  (N'IMS-PT-001', N'IMS1-D', N'NABH6-IMS1-OE-D'),
  (N'IMS-PT-001', N'IMS1-E', N'NABH6-IMS1-OE-E'),
  (N'IMS-PT-001', N'IMS1-F', N'NABH6-IMS1-OE-F'),
  (N'IMS-PT-001', N'IMS1-G', N'NABH6-IMS1-OE-G'),
  (N'IMS-PT-001', N'IMS1-H', N'NABH6-IMS1-OE-H'),
  (N'IMS-PT-002', N'IMS2-A', N'NABH6-IMS2-OE-A'),
  (N'IMS-PT-002', N'IMS2-B', N'NABH6-IMS2-OE-B'),
  (N'IMS-PT-002', N'IMS2-C', N'NABH6-IMS2-OE-C'),
  (N'IMS-PT-002', N'IMS2-D', N'NABH6-IMS2-OE-D'),
  (N'IMS-PT-002', N'IMS2-E', N'NABH6-IMS2-OE-E'),
  (N'IMS-PT-003', N'IMS3-A', N'NABH6-IMS3-OE-A'),
  (N'IMS-PT-003', N'IMS3-B', N'NABH6-IMS3-OE-B'),
  (N'IMS-PT-003', N'IMS3-C', N'NABH6-IMS3-OE-C'),
  (N'IMS-PT-003', N'IMS3-D', N'NABH6-IMS3-OE-D'),
  (N'IMS-PT-003', N'IMS3-E', N'NABH6-IMS3-OE-E'),
  (N'IMS-PT-003', N'IMS3-F', N'NABH6-IMS3-OE-F'),
  (N'IMS-PT-003', N'IMS3-G', N'NABH6-IMS3-OE-G'),
  (N'IMS-PT-004', N'IMS4-A', N'NABH6-IMS4-OE-A'),
  (N'IMS-PT-004', N'IMS4-B', N'NABH6-IMS4-OE-B'),
  (N'IMS-PT-004', N'IMS4-C', N'NABH6-IMS4-OE-C'),
  (N'IMS-PT-004', N'IMS4-D', N'NABH6-IMS4-OE-D'),
  (N'IMS-PT-004', N'IMS4-E', N'NABH6-IMS4-OE-E'),
  (N'IMS-PT-004', N'IMS4-F', N'NABH6-IMS4-OE-F'),
  (N'IMS-PT-004', N'IMS4-G', N'NABH6-IMS4-OE-G'),
  (N'IMS-PT-004', N'IMS4-H', N'NABH6-IMS4-OE-H'),
  (N'IMS-PT-005', N'IMS5-A', N'NABH6-IMS5-OE-A'),
  (N'IMS-PT-005', N'IMS5-B', N'NABH6-IMS5-OE-B'),
  (N'IMS-PT-005', N'IMS5-C', N'NABH6-IMS5-OE-C'),
  (N'IMS-PT-005', N'IMS5-D', N'NABH6-IMS5-OE-D'),
  (N'IMS-PT-005', N'IMS5-E', N'NABH6-IMS5-OE-E'),
  (N'IMS-PT-005', N'IMS5-F', N'NABH6-IMS5-OE-F'),
  (N'IMS-PT-006', N'IMS6-A', N'NABH6-IMS6-OE-A'),
  (N'IMS-PT-006', N'IMS6-B', N'NABH6-IMS6-OE-B'),
  (N'IMS-PT-006', N'IMS6-C', N'NABH6-IMS6-OE-C'),
  (N'IMS-PT-006', N'IMS6-D', N'NABH6-IMS6-OE-D'),
  (N'IMS-PT-007', N'IMS7-A', N'NABH6-IMS7-OE-A'),
  (N'IMS-PT-007', N'IMS7-B', N'NABH6-IMS7-OE-B'),
  (N'IMS-PT-007', N'IMS7-C', N'NABH6-IMS7-OE-C'),
  (N'IMS-PT-007', N'IMS7-D', N'NABH6-IMS7-OE-D'),
  (N'IMS-PT-007', N'IMS7-E', N'NABH6-IMS7-OE-E'),
  (N'IMS-PT-007', N'IMS7-F', N'NABH6-IMS7-OE-F'),
  (N'IMS-PT-007', N'IMS7-G', N'NABH6-IMS7-OE-G'),
  (N'IPC-PT-001', N'IPC-01-A', N'NABH6-IPC1-OE-A'),
  (N'IPC-PT-001', N'IPC-01-B', N'NABH6-IPC1-OE-B'),
  (N'IPC-PT-001', N'IPC-01-C', N'NABH6-IPC1-OE-C'),
  (N'IPC-PT-001', N'IPC-01-D', N'NABH6-IPC1-OE-D'),
  (N'IPC-PT-001', N'IPC-01-E', N'NABH6-IPC1-OE-E'),
  (N'IPC-PT-001', N'IPC-01-F', N'NABH6-IPC1-OE-F'),
  (N'IPC-PT-001', N'IPC-01-G', N'NABH6-IPC1-OE-G'),
  (N'IPC-PT-001', N'IPC-01-H', N'NABH6-IPC1-OE-H'),
  (N'IPC-PT-001', N'IPC-01-I', N'NABH6-IPC1-OE-I'),
  (N'IPC-PT-001', N'IPC-01-J', N'NABH6-IPC1-OE-J'),
  (N'IPC-PT-002', N'IPC-02-A', N'NABH6-IPC2-OE-A'),
  (N'IPC-PT-002', N'IPC-02-B', N'NABH6-IPC2-OE-B'),
  (N'IPC-PT-002', N'IPC-02-C', N'NABH6-IPC2-OE-C'),
  (N'IPC-PT-002', N'IPC-02-D', N'NABH6-IPC2-OE-D'),
  (N'IPC-PT-003', N'IPC-03-A', N'NABH6-IPC3-OE-A'),
  (N'IPC-PT-003', N'IPC-03-B', N'NABH6-IPC3-OE-B'),
  (N'IPC-PT-003', N'IPC-03-C', N'NABH6-IPC3-OE-C'),
  (N'IPC-PT-003', N'IPC-03-D', N'NABH6-IPC3-OE-D'),
  (N'IPC-PT-003', N'IPC-03-E', N'NABH6-IPC3-OE-E'),
  (N'IPC-PT-003', N'IPC-03-F', N'NABH6-IPC3-OE-F'),
  (N'IPC-PT-004', N'IPC-04-A', N'NABH6-IPC4-OE-A'),
  (N'IPC-PT-004', N'IPC-04-B', N'NABH6-IPC4-OE-B'),
  (N'IPC-PT-004', N'IPC-04-C', N'NABH6-IPC4-OE-C'),
  (N'IPC-PT-004', N'IPC-04-D', N'NABH6-IPC4-OE-D'),
  (N'IPC-PT-004', N'IPC-04-E', N'NABH6-IPC4-OE-E'),
  (N'IPC-PT-004', N'IPC-04-F', N'NABH6-IPC4-OE-F'),
  (N'IPC-PT-005', N'IPC-05-A', N'NABH6-IPC5-OE-A'),
  (N'IPC-PT-005', N'IPC-05-B', N'NABH6-IPC5-OE-B'),
  (N'IPC-PT-005', N'IPC-05-C', N'NABH6-IPC5-OE-C'),
  (N'IPC-PT-005', N'IPC-05-D', N'NABH6-IPC5-OE-D'),
  (N'IPC-PT-006', N'IPC-06-A', N'NABH6-IPC6-OE-A'),
  (N'IPC-PT-006', N'IPC-06-B', N'NABH6-IPC6-OE-B'),
  (N'IPC-PT-006', N'IPC-06-C', N'NABH6-IPC6-OE-C'),
  (N'IPC-PT-006', N'IPC-06-D', N'NABH6-IPC6-OE-D'),
  (N'IPC-PT-006', N'IPC-06-E', N'NABH6-IPC6-OE-E'),
  (N'IPC-PT-006', N'IPC-06-F', N'NABH6-IPC6-OE-F'),
  (N'IPC-PT-006', N'IPC-06-G', N'NABH6-IPC6-OE-G'),
  (N'IPC-PT-006', N'IPC-06-H', N'NABH6-IPC6-OE-H'),
  (N'IPC-PT-006', N'IPC-06-I', N'NABH6-IPC6-OE-I'),
  (N'IPC-PT-007', N'IPC-07-A', N'NABH6-IPC7-OE-A'),
  (N'IPC-PT-007', N'IPC-07-B', N'NABH6-IPC7-OE-B'),
  (N'IPC-PT-007', N'IPC-07-C', N'NABH6-IPC7-OE-C'),
  (N'IPC-PT-007', N'IPC-07-D', N'NABH6-IPC7-OE-D'),
  (N'IPC-PT-007', N'IPC-07-E', N'NABH6-IPC7-OE-E'),
  (N'IPC-PT-008', N'IPC-08-A', N'NABH6-IPC8-OE-A');
INSERT #pom(prac_code, obl_code, src_id) VALUES
  (N'IPC-PT-008', N'IPC-08-B', N'NABH6-IPC8-OE-B'),
  (N'IPC-PT-008', N'IPC-08-C', N'NABH6-IPC8-OE-C'),
  (N'IPC-PT-008', N'IPC-08-D', N'NABH6-IPC8-OE-D'),
  (N'IPC-PT-008', N'IPC-08-E', N'NABH6-IPC8-OE-E'),
  (N'MOM-PT-001', N'MOM1-A', N'NABH6-MOM1-OE-A'),
  (N'MOM-PT-001', N'MOM1-B', N'NABH6-MOM1-OE-B'),
  (N'MOM-PT-001', N'MOM1-C', N'NABH6-MOM1-OE-C'),
  (N'MOM-PT-001', N'MOM1-D', N'NABH6-MOM1-OE-D'),
  (N'MOM-PT-001', N'MOM1-E', N'NABH6-MOM1-OE-E'),
  (N'MOM-PT-002', N'MOM2-A', N'NABH6-MOM2-OE-A'),
  (N'MOM-PT-002', N'MOM2-B', N'NABH6-MOM2-OE-B'),
  (N'MOM-PT-002', N'MOM2-C', N'NABH6-MOM2-OE-C'),
  (N'MOM-PT-002', N'MOM2-D', N'NABH6-MOM2-OE-D'),
  (N'MOM-PT-002', N'MOM2-E', N'NABH6-MOM2-OE-E'),
  (N'MOM-PT-002', N'MOM2-F', N'NABH6-MOM2-OE-F'),
  (N'MOM-PT-003', N'MOM3-A', N'NABH6-MOM3-OE-A'),
  (N'MOM-PT-003', N'MOM3-B', N'NABH6-MOM3-OE-B'),
  (N'MOM-PT-003', N'MOM3-C', N'NABH6-MOM3-OE-C'),
  (N'MOM-PT-003', N'MOM3-D', N'NABH6-MOM3-OE-D'),
  (N'MOM-PT-003', N'MOM3-E', N'NABH6-MOM3-OE-E'),
  (N'MOM-PT-003', N'MOM3-F', N'NABH6-MOM3-OE-F'),
  (N'MOM-PT-003', N'MOM3-G', N'NABH6-MOM3-OE-G'),
  (N'MOM-PT-004', N'MOM4-A', N'NABH6-MOM4-OE-A'),
  (N'MOM-PT-004', N'MOM4-B', N'NABH6-MOM4-OE-B'),
  (N'MOM-PT-004', N'MOM4-C', N'NABH6-MOM4-OE-C'),
  (N'MOM-PT-004', N'MOM4-D', N'NABH6-MOM4-OE-D'),
  (N'MOM-PT-004', N'MOM4-E', N'NABH6-MOM4-OE-E'),
  (N'MOM-PT-004', N'MOM4-F', N'NABH6-MOM4-OE-F'),
  (N'MOM-PT-004', N'MOM4-G', N'NABH6-MOM4-OE-G'),
  (N'MOM-PT-004', N'MOM4-H', N'NABH6-MOM4-OE-H'),
  (N'MOM-PT-005', N'MOM5-A', N'NABH6-MOM5-OE-A'),
  (N'MOM-PT-005', N'MOM5-B', N'NABH6-MOM5-OE-B'),
  (N'MOM-PT-005', N'MOM5-C', N'NABH6-MOM5-OE-C'),
  (N'MOM-PT-005', N'MOM5-D', N'NABH6-MOM5-OE-D'),
  (N'MOM-PT-006', N'MOM6-A', N'NABH6-MOM6-OE-A'),
  (N'MOM-PT-006', N'MOM6-B', N'NABH6-MOM6-OE-B'),
  (N'MOM-PT-006', N'MOM6-C', N'NABH6-MOM6-OE-C'),
  (N'MOM-PT-006', N'MOM6-D', N'NABH6-MOM6-OE-D'),
  (N'MOM-PT-006', N'MOM6-E', N'NABH6-MOM6-OE-E'),
  (N'MOM-PT-006', N'MOM6-F', N'NABH6-MOM6-OE-F'),
  (N'MOM-PT-007', N'MOM7-A', N'NABH6-MOM7-OE-A'),
  (N'MOM-PT-007', N'MOM7-B', N'NABH6-MOM7-OE-B'),
  (N'MOM-PT-007', N'MOM7-C', N'NABH6-MOM7-OE-C'),
  (N'MOM-PT-007', N'MOM7-D', N'NABH6-MOM7-OE-D'),
  (N'MOM-PT-007', N'MOM7-E', N'NABH6-MOM7-OE-E'),
  (N'MOM-PT-007', N'MOM7-F', N'NABH6-MOM7-OE-F'),
  (N'MOM-PT-007', N'MOM7-G', N'NABH6-MOM7-OE-G'),
  (N'MOM-PT-007', N'MOM7-H', N'NABH6-MOM7-OE-H'),
  (N'MOM-PT-007', N'MOM7-I', N'NABH6-MOM7-OE-I'),
  (N'MOM-PT-007', N'MOM7-J', N'NABH6-MOM7-OE-J'),
  (N'MOM-PT-007', N'MOM7-K', N'NABH6-MOM7-OE-K'),
  (N'MOM-PT-008', N'MOM8-A', N'NABH6-MOM8-OE-A'),
  (N'MOM-PT-008', N'MOM8-B', N'NABH6-MOM8-OE-B'),
  (N'MOM-PT-008', N'MOM8-C', N'NABH6-MOM8-OE-C'),
  (N'MOM-PT-008', N'MOM8-D', N'NABH6-MOM8-OE-D'),
  (N'MOM-PT-008', N'MOM8-E', N'NABH6-MOM8-OE-E'),
  (N'MOM-PT-008', N'MOM8-F', N'NABH6-MOM8-OE-F'),
  (N'MOM-PT-009', N'MOM9-A', N'NABH6-MOM9-OE-A'),
  (N'MOM-PT-009', N'MOM9-B', N'NABH6-MOM9-OE-B'),
  (N'MOM-PT-009', N'MOM9-C', N'NABH6-MOM9-OE-C'),
  (N'MOM-PT-009', N'MOM9-D', N'NABH6-MOM9-OE-D'),
  (N'MOM-PT-009', N'MOM9-E', N'NABH6-MOM9-OE-E'),
  (N'MOM-PT-010', N'MOM10-A', N'NABH6-MOM10-OE-A'),
  (N'MOM-PT-010', N'MOM10-B', N'NABH6-MOM10-OE-B'),
  (N'MOM-PT-010', N'MOM10-C', N'NABH6-MOM10-OE-C'),
  (N'MOM-PT-010', N'MOM10-D', N'NABH6-MOM10-OE-D'),
  (N'MOM-PT-010', N'MOM10-E', N'NABH6-MOM10-OE-E'),
  (N'MOM-PT-011', N'MOM11-A', N'NABH6-MOM11-OE-A'),
  (N'MOM-PT-011', N'MOM11-B', N'NABH6-MOM11-OE-B'),
  (N'MOM-PT-011', N'MOM11-C', N'NABH6-MOM11-OE-C'),
  (N'MOM-PT-011', N'MOM11-D', N'NABH6-MOM11-OE-D'),
  (N'MOM-PT-011', N'MOM11-E', N'NABH6-MOM11-OE-E'),
  (N'PRE-PT-001', N'PRE1-A', N'NABH6-PRE1-OE-A'),
  (N'PRE-PT-001', N'PRE1-B', N'NABH6-PRE1-OE-B'),
  (N'PRE-PT-001', N'PRE1-C', N'NABH6-PRE1-OE-C'),
  (N'PRE-PT-001', N'PRE1-D', N'NABH6-PRE1-OE-D'),
  (N'PRE-PT-001', N'PRE1-E', N'NABH6-PRE1-OE-E'),
  (N'PRE-PT-002', N'PRE2-A', N'NABH6-PRE2-OE-A'),
  (N'PRE-PT-002', N'PRE2-B', N'NABH6-PRE2-OE-B'),
  (N'PRE-PT-002', N'PRE2-C', N'NABH6-PRE2-OE-C'),
  (N'PRE-PT-002', N'PRE2-D', N'NABH6-PRE2-OE-D'),
  (N'PRE-PT-002', N'PRE2-E', N'NABH6-PRE2-OE-E'),
  (N'PRE-PT-002', N'PRE2-F', N'NABH6-PRE2-OE-F'),
  (N'PRE-PT-002', N'PRE2-G', N'NABH6-PRE2-OE-G'),
  (N'PRE-PT-002', N'PRE2-H', N'NABH6-PRE2-OE-H'),
  (N'PRE-PT-002', N'PRE2-I', N'NABH6-PRE2-OE-I'),
  (N'PRE-PT-002', N'PRE2-J', N'NABH6-PRE2-OE-J'),
  (N'PRE-PT-002', N'PRE2-K', N'NABH6-PRE2-OE-K'),
  (N'PRE-PT-002', N'PRE2-L', N'NABH6-PRE2-OE-L'),
  (N'PRE-PT-003', N'PRE3-A', N'NABH6-PRE3-OE-A'),
  (N'PRE-PT-003', N'PRE3-B', N'NABH6-PRE3-OE-B'),
  (N'PRE-PT-003', N'PRE3-C', N'NABH6-PRE3-OE-C'),
  (N'PRE-PT-003', N'PRE3-D', N'NABH6-PRE3-OE-D'),
  (N'PRE-PT-003', N'PRE3-E', N'NABH6-PRE3-OE-E'),
  (N'PRE-PT-004', N'PRE4-A', N'NABH6-PRE4-OE-A'),
  (N'PRE-PT-004', N'PRE4-B', N'NABH6-PRE4-OE-B'),
  (N'PRE-PT-004', N'PRE4-C', N'NABH6-PRE4-OE-C'),
  (N'PRE-PT-004', N'PRE4-D', N'NABH6-PRE4-OE-D'),
  (N'PRE-PT-004', N'PRE4-E', N'NABH6-PRE4-OE-E'),
  (N'PRE-PT-005', N'PRE5-A', N'NABH6-PRE5-OE-A'),
  (N'PRE-PT-005', N'PRE5-B', N'NABH6-PRE5-OE-B'),
  (N'PRE-PT-005', N'PRE5-C', N'NABH6-PRE5-OE-C'),
  (N'PRE-PT-005', N'PRE5-D', N'NABH6-PRE5-OE-D'),
  (N'PRE-PT-005', N'PRE5-E', N'NABH6-PRE5-OE-E'),
  (N'PRE-PT-005', N'PRE5-F', N'NABH6-PRE5-OE-F'),
  (N'PRE-PT-005', N'PRE5-G', N'NABH6-PRE5-OE-G'),
  (N'PRE-PT-005', N'PRE5-H', N'NABH6-PRE5-OE-H'),
  (N'PRE-PT-005', N'PRE5-I', N'NABH6-PRE5-OE-I'),
  (N'PRE-PT-005', N'PRE5-J', N'NABH6-PRE5-OE-J'),
  (N'PRE-PT-006', N'PRE6-A', N'NABH6-PRE6-OE-A'),
  (N'PRE-PT-006', N'PRE6-B', N'NABH6-PRE6-OE-B'),
  (N'PRE-PT-006', N'PRE6-C', N'NABH6-PRE6-OE-C'),
  (N'PRE-PT-006', N'PRE6-D', N'NABH6-PRE6-OE-D'),
  (N'PRE-PT-007', N'PRE7-A', N'NABH6-PRE7-OE-A'),
  (N'PRE-PT-007', N'PRE7-B', N'NABH6-PRE7-OE-B'),
  (N'PRE-PT-007', N'PRE7-C', N'NABH6-PRE7-OE-C'),
  (N'PRE-PT-007', N'PRE7-D', N'NABH6-PRE7-OE-D'),
  (N'PRE-PT-007', N'PRE7-E', N'NABH6-PRE7-OE-E'),
  (N'PRE-PT-007', N'PRE7-F', N'NABH6-PRE7-OE-F'),
  (N'PRE-PT-008', N'PRE8-A', N'NABH6-PRE8-OE-A'),
  (N'PRE-PT-008', N'PRE8-B', N'NABH6-PRE8-OE-B'),
  (N'PRE-PT-008', N'PRE8-C', N'NABH6-PRE8-OE-C'),
  (N'PRE-PT-008', N'PRE8-D', N'NABH6-PRE8-OE-D'),
  (N'PRE-PT-008', N'PRE8-E', N'NABH6-PRE8-OE-E'),
  (N'PSQ-PT-001', N'PSQ1-A', N'NABH6-PSQ1-OE-A'),
  (N'PSQ-PT-001', N'PSQ1-B', N'NABH6-PSQ1-OE-B'),
  (N'PSQ-PT-001', N'PSQ1-C', N'NABH6-PSQ1-OE-C'),
  (N'PSQ-PT-001', N'PSQ1-D', N'NABH6-PSQ1-OE-D'),
  (N'PSQ-PT-001', N'PSQ1-E', N'NABH6-PSQ1-OE-E'),
  (N'PSQ-PT-001', N'PSQ1-F', N'NABH6-PSQ1-OE-F'),
  (N'PSQ-PT-001', N'PSQ1-G', N'NABH6-PSQ1-OE-G'),
  (N'PSQ-PT-002', N'PSQ2-A', N'NABH6-PSQ2-OE-A'),
  (N'PSQ-PT-002', N'PSQ2-B', N'NABH6-PSQ2-OE-B'),
  (N'PSQ-PT-002', N'PSQ2-C', N'NABH6-PSQ2-OE-C'),
  (N'PSQ-PT-002', N'PSQ2-D', N'NABH6-PSQ2-OE-D'),
  (N'PSQ-PT-002', N'PSQ2-E', N'NABH6-PSQ2-OE-E'),
  (N'PSQ-PT-002', N'PSQ2-F', N'NABH6-PSQ2-OE-F'),
  (N'PSQ-PT-002', N'PSQ2-G', N'NABH6-PSQ2-OE-G'),
  (N'PSQ-PT-002', N'PSQ2-H', N'NABH6-PSQ2-OE-H'),
  (N'PSQ-PT-002', N'PSQ2-I', N'NABH6-PSQ2-OE-I'),
  (N'PSQ-PT-003', N'PSQ3-A', N'NABH6-PSQ3-OE-A'),
  (N'PSQ-PT-003', N'PSQ3-B', N'NABH6-PSQ3-OE-B'),
  (N'PSQ-PT-003', N'PSQ3-C', N'NABH6-PSQ3-OE-C'),
  (N'PSQ-PT-003', N'PSQ3-D', N'NABH6-PSQ3-OE-D'),
  (N'PSQ-PT-003', N'PSQ3-E', N'NABH6-PSQ3-OE-E'),
  (N'PSQ-PT-003', N'PSQ3-F', N'NABH6-PSQ3-OE-F'),
  (N'PSQ-PT-003', N'PSQ3-G', N'NABH6-PSQ3-OE-G'),
  (N'PSQ-PT-003', N'PSQ3-H', N'NABH6-PSQ3-OE-H'),
  (N'PSQ-PT-004', N'PSQ4-A', N'NABH6-PSQ4-OE-A'),
  (N'PSQ-PT-004', N'PSQ4-B', N'NABH6-PSQ4-OE-B'),
  (N'PSQ-PT-004', N'PSQ4-C', N'NABH6-PSQ4-OE-C'),
  (N'PSQ-PT-004', N'PSQ4-D', N'NABH6-PSQ4-OE-D'),
  (N'PSQ-PT-005', N'PSQ5-A', N'NABH6-PSQ5-OE-A'),
  (N'PSQ-PT-005', N'PSQ5-B', N'NABH6-PSQ5-OE-B'),
  (N'PSQ-PT-005', N'PSQ5-C', N'NABH6-PSQ5-OE-C'),
  (N'PSQ-PT-005', N'PSQ5-D', N'NABH6-PSQ5-OE-D'),
  (N'PSQ-PT-005', N'PSQ5-E', N'NABH6-PSQ5-OE-E'),
  (N'PSQ-PT-005', N'PSQ5-F', N'NABH6-PSQ5-OE-F'),
  (N'PSQ-PT-006', N'PSQ6-A', N'NABH6-PSQ6-OE-A'),
  (N'PSQ-PT-006', N'PSQ6-B', N'NABH6-PSQ6-OE-B'),
  (N'PSQ-PT-006', N'PSQ6-C', N'NABH6-PSQ6-OE-C'),
  (N'PSQ-PT-006', N'PSQ6-D', N'NABH6-PSQ6-OE-D'),
  (N'PSQ-PT-006', N'PSQ6-E', N'NABH6-PSQ6-OE-E'),
  (N'PSQ-PT-006', N'PSQ6-F', N'NABH6-PSQ6-OE-F'),
  (N'PSQ-PT-007', N'PSQ7-A', N'NABH6-PSQ7-OE-A'),
  (N'PSQ-PT-007', N'PSQ7-B', N'NABH6-PSQ7-OE-B'),
  (N'PSQ-PT-007', N'PSQ7-C', N'NABH6-PSQ7-OE-C'),
  (N'PSQ-PT-007', N'PSQ7-D', N'NABH6-PSQ7-OE-D'),
  (N'PSQ-PT-007', N'PSQ7-E', N'NABH6-PSQ7-OE-E'),
  (N'PSQ-PT-007', N'PSQ7-F', N'NABH6-PSQ7-OE-F'),
  (N'ROM-PT-001', N'ROM1-A', N'NABH6-ROM1-OE-A'),
  (N'ROM-PT-001', N'ROM1-B', N'NABH6-ROM1-OE-B'),
  (N'ROM-PT-001', N'ROM1-C', N'NABH6-ROM1-OE-C'),
  (N'ROM-PT-001', N'ROM1-D', N'NABH6-ROM1-OE-D'),
  (N'ROM-PT-001', N'ROM1-E', N'NABH6-ROM1-OE-E'),
  (N'ROM-PT-001', N'ROM1-F', N'NABH6-ROM1-OE-F'),
  (N'ROM-PT-001', N'ROM1-G', N'NABH6-ROM1-OE-G'),
  (N'ROM-PT-001', N'ROM1-H', N'NABH6-ROM1-OE-H'),
  (N'ROM-PT-001', N'ROM1-I', N'NABH6-ROM1-OE-I'),
  (N'ROM-PT-002', N'ROM2-A', N'NABH6-ROM2-OE-A'),
  (N'ROM-PT-002', N'ROM2-B', N'NABH6-ROM2-OE-B'),
  (N'ROM-PT-002', N'ROM2-C', N'NABH6-ROM2-OE-C'),
  (N'ROM-PT-002', N'ROM2-D', N'NABH6-ROM2-OE-D'),
  (N'ROM-PT-003', N'ROM3-A', N'NABH6-ROM3-OE-A'),
  (N'ROM-PT-003', N'ROM3-B', N'NABH6-ROM3-OE-B'),
  (N'ROM-PT-003', N'ROM3-C', N'NABH6-ROM3-OE-C'),
  (N'ROM-PT-003', N'ROM3-D', N'NABH6-ROM3-OE-D'),
  (N'ROM-PT-003', N'ROM3-E', N'NABH6-ROM3-OE-E'),
  (N'ROM-PT-003', N'ROM3-F', N'NABH6-ROM3-OE-F'),
  (N'ROM-PT-003', N'ROM3-G', N'NABH6-ROM3-OE-G'),
  (N'ROM-PT-004', N'ROM4-A', N'NABH6-ROM4-OE-A'),
  (N'ROM-PT-004', N'ROM4-B', N'NABH6-ROM4-OE-B'),
  (N'ROM-PT-004', N'ROM4-C', N'NABH6-ROM4-OE-C'),
  (N'ROM-PT-004', N'ROM4-D', N'NABH6-ROM4-OE-D'),
  (N'ROM-PT-004', N'ROM4-E', N'NABH6-ROM4-OE-E'),
  (N'ROM-PT-005', N'ROM5-A', N'NABH6-ROM5-OE-A'),
  (N'ROM-PT-005', N'ROM5-B', N'NABH6-ROM5-OE-B'),
  (N'ROM-PT-005', N'ROM5-C', N'NABH6-ROM5-OE-C'),
  (N'ROM-PT-005', N'ROM5-D', N'NABH6-ROM5-OE-D'),
  (N'ROM-PT-005', N'ROM5-E', N'NABH6-ROM5-OE-E'),
  (N'ROM-PT-005', N'ROM5-F', N'NABH6-ROM5-OE-F'),
  (N'ROM-PT-006', N'ROM6-A', N'NABH6-ROM6-OE-A'),
  (N'ROM-PT-006', N'ROM6-B', N'NABH6-ROM6-OE-B'),
  (N'ROM-PT-006', N'ROM6-C', N'NABH6-ROM6-OE-C'),
  (N'ROM-PT-006', N'ROM6-D', N'NABH6-ROM6-OE-D'),
  (N'ROM-PT-006', N'ROM6-E', N'NABH6-ROM6-OE-E'),
  (N'ROM-PT-006', N'ROM6-F', N'NABH6-ROM6-OE-F');

-- ---------------------------------------------------------------------
-- 2. Collision checks (nothing written yet)
-- ---------------------------------------------------------------------
DECLARE @list NVARCHAR(MAX), @msg NVARCHAR(2048);

IF EXISTS(SELECT 1 FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
          WHERE a.artifact_code = @art_code AND r.version_no = @version)
    THROW 58901, '089: release NABH-HOSP / 6th Edition already exists. Run the rollback first if you want to reload it.', 1;

SELECT @list = STUFF((SELECT TOP 20 N', ' + p.code FROM #prac p
                      WHERE EXISTS(SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_code = p.code)
                      ORDER BY p.code FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, N'');
IF @list IS NOT NULL
BEGIN SET @msg = LEFT(N'089: Practice code(s) already used: ' + @list, 2000); THROW 58902, @msg, 1; END

SELECT @list = STUFF((SELECT TOP 20 N' | ' + o.code + N' ' + LEFT(o.name, 60) FROM #obl o
                      WHERE EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation x
                                   WHERE x.status = N'Active' AND x.obligation_name = o.name)
                      ORDER BY o.code FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 3, N'');
IF @list IS NOT NULL
BEGIN SET @msg = LEFT(N'089: active obligation(s) with the same name already exist: ' + @list, 2000); THROW 58903, @msg, 1; END

BEGIN TRY
BEGIN TRAN;

DECLARE @active_status_id BIGINT = (SELECT TOP 1 reference_option_id FROM GRAC_New.reference_option
                                    WHERE option_group = N'status-active' AND option_value = N'Active');

-- ---------------------------------------------------------------------
-- 3. Authority, Artifact, Release
-- ---------------------------------------------------------------------
DECLARE @authority_id BIGINT = (SELECT TOP 1 authority_id FROM GRAC_New.authority WHERE authority_code = @auth_code ORDER BY CASE WHEN status = N'Active' THEN 0 ELSE 1 END);
IF @authority_id IS NULL
BEGIN
    INSERT GRAC_New.authority(authority_name, authority_code, description, jurisdiction, website, status, entered_by, entered_dt)
    VALUES(N'National Accreditation Board for Hospitals & Healthcare Providers', @auth_code, NULL, N'India', N'https://nabh.co', N'Active', @by, SYSUTCDATETIME());
    SET @authority_id = SCOPE_IDENTITY();
END

DECLARE @artifact_id BIGINT = (SELECT TOP 1 artifact_id FROM GRAC_New.artifact WHERE artifact_code = @art_code ORDER BY CASE WHEN status = N'Active' THEN 0 ELSE 1 END);
IF @artifact_id IS NULL
BEGIN
    INSERT GRAC_New.artifact(authority_id, artifact_name, artifact_code, description, artifact_category, industry, jurisdiction, status, entered_by, entered_dt)
    VALUES(@authority_id, N'NABH Accreditation Standards for Hospitals', @art_code, N'NABH accreditation standards for hospitals: chapters, standards and objective elements.', N'Accreditation Standard', N'Healthcare', N'India', N'Active', @by, SYSUTCDATETIME());
    SET @artifact_id = SCOPE_IDENTITY();
END

INSERT GRAC_New.release(artifact_id, version_no, effective_dt, end_dt, release_notes, status, entered_by, entered_dt)
VALUES(@artifact_id, @version, N'2025-01-01', NULL, N'NABH Accreditation Standards for Hospitals, 6th Edition, effective 1 January 2025. Loaded from GRAC_NABH_6th_Edition_Draft_v33.xlsx by migration 089.', N'Active', @by, SYSUTCDATETIME());
DECLARE @release_id BIGINT = SCOPE_IDENTITY();

-- ---------------------------------------------------------------------
-- 4. Source Classification
-- ---------------------------------------------------------------------
INSERT GRAC_New.statement_classification(release_id, classification_code, classification_scheme, classification_name, description, display_order, status, entered_by)
VALUES (@release_id, N'Core', N'NABH Assessment Level', N'Core', NULL, 1, N'Active', @by), (@release_id, N'Commitment', N'NABH Assessment Level', N'Commitment', NULL, 2, N'Active', @by), (@release_id, N'Achievement', N'NABH Assessment Level', N'Achievement', NULL, 3, N'Active', @by), (@release_id, N'Excellence', N'NABH Assessment Level', N'Excellence', NULL, 4, N'Active', @by);

-- ---------------------------------------------------------------------
-- 5. Source Structure: chapters, then standards under them
-- ---------------------------------------------------------------------
INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, NULL, 1, N'Chapter', c.chapter_code, LEFT(c.chapter_name, 500), NULL, c.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #chap c;

INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, ch.structure_node_id, 2, N'Standard', s.std_ref, LEFT(s.std_text, 500), s.std_text, s.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #std s
JOIN GRAC_New.source_structure_node ch
  ON ch.release_id = @release_id AND ch.node_level = 1 AND ch.node_reference = s.chapter_code;

-- ---------------------------------------------------------------------
-- 6. Source Statements (objective elements) + classification
-- ---------------------------------------------------------------------
INSERT GRAC_New.framework_statement(release_id, structure_node_id, statement_reference, statement_title, statement_text, statement_type, remarks, display_order, status, entered_by, entered_dt)
SELECT @release_id, n.structure_node_id, s.stmt_ref, s.stmt_title, s.stmt_text, N'Objective Element', s.remarks, s.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #stmt s
JOIN GRAC_New.source_structure_node n
  ON n.release_id = @release_id AND n.node_level = 2 AND n.node_reference = s.std_ref;

UPDATE s SET framework_statement_id = fs.framework_statement_id
FROM #stmt s
JOIN GRAC_New.source_structure_node n ON n.release_id = @release_id AND n.node_level = 2 AND n.node_reference = s.std_ref
JOIN GRAC_New.framework_statement fs ON fs.structure_node_id = n.structure_node_id AND fs.statement_reference = s.stmt_ref
                                    AND fs.release_id = @release_id AND fs.entered_by = @by;

IF EXISTS(SELECT 1 FROM #stmt WHERE framework_statement_id IS NULL)
    THROW 58904, '089: some objective elements did not resolve to a new statement.', 1;

INSERT GRAC_New.framework_statement_classification_map(framework_statement_id, statement_classification_id, status, entered_by, entered_dt)
SELECT s.framework_statement_id, sc.statement_classification_id, N'Active', @by, SYSUTCDATETIME()
FROM #stmt s
JOIN GRAC_New.statement_classification sc ON sc.release_id = @release_id AND sc.classification_code = s.classification;

-- ---------------------------------------------------------------------
-- 7. Practices
-- ---------------------------------------------------------------------
INSERT GRAC_New.requirement(requirement_code, requirement_name, requirement_statement, objective, keywords, status, entered_by, entered_dt)
SELECT p.code, p.name, p.statement, p.objective, p.keywords, N'Active', @by, SYSUTCDATETIME()
FROM #prac p;

UPDATE p SET requirement_id = r.requirement_id
FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_code = p.code;

-- ---------------------------------------------------------------------
-- 8. Obligations (master + typed detail)
-- ---------------------------------------------------------------------
DECLARE @max_obligation_before BIGINT = ISNULL((SELECT MAX(obligation_id) FROM GRAC_New.requirement_obligation), 0);

INSERT GRAC_New.requirement_obligation(obligation_name, obligation_text, execution_frequency_id, frequency_type, retention_requirement,
                                       remarks, keywords, obligation_type_id, status_id, status, entered_by, entered_dt)
SELECT o.name, o.obl_text, NULL, NULL, NULL, o.remarks, o.keywords, t.obligation_type_id, @active_status_id, N'Active', @by, SYSUTCDATETIME()
FROM #obl o
JOIN GRAC_New.obligation_type_master t ON t.type_code = o.type_code AND t.status = N'Active';

UPDATE o SET obligation_id = ro.obligation_id
FROM #obl o
JOIN GRAC_New.requirement_obligation ro
  ON ro.obligation_name = o.name AND ro.entered_by = @by AND ro.obligation_id > @max_obligation_before;

IF EXISTS(SELECT 1 FROM #obl WHERE obligation_id IS NULL)
    THROW 58905, '089: some obligations did not resolve to a new row.', 1;

INSERT GRAC_New.obligation_state_rule(obligation_id, attribute, operator, value, unit, tolerance, remarks, status, entered_by)
SELECT o.obligation_id, o.attribute, o.operator, o.state_value, o.unit, o.tolerance, NULL, N'Active', @by
FROM #obl o WHERE o.type_code = N'State';

INSERT GRAC_New.obligation_execution_spec(obligation_id, action, execution_frequency_id, trigger_condition, responsible_party, due_within, remarks, status, entered_by)
SELECT o.obligation_id, o.action, NULL, o.trigger_condition, NULL, NULL, NULL, N'Active', @by
FROM #obl o WHERE o.type_code = N'Execution';

INSERT GRAC_New.obligation_constraint_rule(obligation_id, prohibited_condition, scope, exception_policy, remarks, status, entered_by)
SELECT o.obligation_id, o.prohibited, o.scope, NULL, NULL, N'Active', @by
FROM #obl o WHERE o.type_code = N'Constraint';

-- ---------------------------------------------------------------------
-- 9. Mappings
-- ---------------------------------------------------------------------
-- Obligation -> Statement (Obligation Master > Source Statements)
INSERT GRAC_New.obligation_framework_statement_map(obligation_id, framework_statement_id, status, entered_by)
SELECT o.obligation_id, s.framework_statement_id, N'Active', @by
FROM #som m JOIN #obl o ON o.code = m.obl_code JOIN #stmt s ON s.src_id = m.src_id;

-- Practice -> Statement (Practices - Statement Mapping)
INSERT GRAC_New.framework_statement_requirement_map(framework_statement_id, requirement_id, status, entered_by, entered_dt)
SELECT s.framework_statement_id, p.requirement_id, N'Active', @by, SYSUTCDATETIME()
FROM #psm m JOIN #prac p ON p.code = m.prac_code JOIN #stmt s ON s.src_id = m.src_id;

-- Practice -> Obligation, one matrix row per shared statement (Practices - Obligation Mapping)
INSERT GRAC_New.obligation_requirement_release_map(obligation_id, requirement_id, release_id, framework_statement_id, status, entered_by)
SELECT o.obligation_id, p.requirement_id, @release_id, s.framework_statement_id, N'Active', @by
FROM #pom m JOIN #obl o ON o.code = m.obl_code JOIN #prac p ON p.code = m.prac_code JOIN #stmt s ON s.src_id = m.src_id;

-- ---------------------------------------------------------------------
-- 10. Report
-- ---------------------------------------------------------------------
SELECT 'Release' AS Item, CAST(@release_id AS NVARCHAR(20)) AS Detail
UNION ALL SELECT 'Authority id (new or reused)', CAST(@authority_id AS NVARCHAR(20))
UNION ALL SELECT 'Artifact id (new or reused)', CAST(@artifact_id AS NVARCHAR(20));

SELECT t.Item, t.Loaded, t.Expected, CASE WHEN t.Loaded = t.Expected THEN 'PASS' ELSE 'CHECK' END AS Result
FROM (
          SELECT 'Classifications' AS Item, (SELECT COUNT(*) FROM GRAC_New.statement_classification WHERE release_id = @release_id) AS Loaded, 4 AS Expected
UNION ALL SELECT 'Structure nodes', (SELECT COUNT(*) FROM GRAC_New.source_structure_node WHERE release_id = @release_id), 110
UNION ALL SELECT 'Statements', (SELECT COUNT(*) FROM GRAC_New.framework_statement WHERE release_id = @release_id), 639
UNION ALL SELECT 'Statement classifications', (SELECT COUNT(*) FROM GRAC_New.framework_statement_classification_map m JOIN #stmt s ON s.framework_statement_id = m.framework_statement_id), 639
UNION ALL SELECT 'Practices', (SELECT COUNT(*) FROM #prac WHERE requirement_id IS NOT NULL), 100
UNION ALL SELECT 'Obligations', (SELECT COUNT(*) FROM GRAC_New.requirement_obligation WHERE entered_by = @by AND obligation_id > @max_obligation_before), 700
UNION ALL SELECT 'Obligation -> Statement', (SELECT COUNT(*) FROM GRAC_New.obligation_framework_statement_map m JOIN #obl o ON o.obligation_id = m.obligation_id), 700
UNION ALL SELECT 'Practice -> Statement', (SELECT COUNT(*) FROM GRAC_New.framework_statement_requirement_map m JOIN #prac p ON p.requirement_id = m.requirement_id), 646
UNION ALL SELECT 'Practice -> Obligation rows', (SELECT COUNT(*) FROM GRAC_New.obligation_requirement_release_map WHERE release_id = @release_id), 707
) t;

SELECT t.type_code AS ObligationType, COUNT(*) AS Loaded
FROM #obl o JOIN GRAC_New.obligation_type_master t ON t.type_code = o.type_code
GROUP BY t.type_code;

IF @commit = 1
BEGIN
    COMMIT;
    PRINT '089: NABH 6th Edition loaded and COMMITTED.';
END
ELSE
BEGIN
    ROLLBACK;
    PRINT '089: PREVIEW only -- everything above was ROLLED BACK. Set @commit = 1 to keep it.';
END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO

SET NOEXEC OFF;
GO

/* ======================================================================================
   #4  Students missing state ID / Ed-Fi ID
   --------------------------------------------------------------------------------------
   Status:    Needs review
   Category:  Delaware DOE
   Type:      Validation · Priority 1 · Run Ongoing
   Purpose:   Active students and staff whose state ID (which is their Ed-Fi ID in
              Delaware) is missing or doesn't match their local number. Students: state
              ID must equal student number. Staff: staff state ID must equal staff number.
   Output:    One row per problem: person type, local number, state ID, name, school,
              grade or role, issue
   Tables:    Calendar, School, Enrollment, EmploymentAssignment, Person, Identity
   Params:    @endYear, @schoolID, @asOf (today)  (change them in the PARAMETERS block
              below)
   Check:     Delaware rule: state ID = Ed-Fi ID = local number. IDs are compared as
              trimmed text, so a leading-zero difference counts as a mismatch.
   --------------------------------------------------------------------------------------
   HOW TO USE: copy this whole file and paste it into IC's data extract tool.
   This header is a SQL comment, so it is ignored when the query runs.
   ====================================================================================== */
SET NOCOUNT ON;

-- ===== PARAMETERS ==========================================================
DECLARE @endYear  int = (SELECT TOP 1 endYear FROM SchoolYear WHERE active = 1);
DECLARE @schoolID int = NULL;   -- NULL = all schools
DECLARE @asOf     date = CONVERT(date, GETDATE());
-- ===========================================================================

WITH stu AS (   -- one row per active student (their primary school today)
    SELECT e.personID, c.schoolID, s.name AS schoolName, c.endYear, e.grade,
           ROW_NUMBER() OVER (PARTITION BY e.personID ORDER BY e.startDate DESC) AS rn
    FROM Enrollment e
    JOIN Calendar c ON c.calendarID = e.calendarID
    JOIN School   s ON s.schoolID   = c.schoolID
    WHERE c.endYear = @endYear
      AND c.exclude = 0 AND c.summerSchool = 0 AND s.exclude = 0
      AND e.serviceType = 'P'
      AND e.startDate <= @asOf AND (e.endDate IS NULL OR e.endDate >= @asOf)
      AND (@schoolID IS NULL OR c.schoolID = @schoolID)
),
staff AS (      -- one row per active staff person (first school by assignment start)
    SELECT ea.personID, ea.schoolID, s.name AS schoolName,
           CASE WHEN ea.teacher = 1 THEN 'Teacher' WHEN ea.counselor = 1 THEN 'Counselor' ELSE 'Staff' END AS staffRole,
           ROW_NUMBER() OVER (PARTITION BY ea.personID ORDER BY ea.startDate) AS rn
    FROM EmploymentAssignment ea
    JOIN School s ON s.schoolID = ea.schoolID
    WHERE s.exclude = 0
      AND (ea.startDate IS NULL OR ea.startDate <= @asOf)
      AND (ea.endDate IS NULL OR ea.endDate >= @asOf)
      AND (@schoolID IS NULL OR ea.schoolID = @schoolID)
),
ids AS (        -- trimmed IDs, blanks turned into NULL
    SELECT 'Student' AS personType, st.personID, st.schoolID, st.schoolName, st.endYear, st.grade,
           CAST(NULL AS varchar(20)) AS staffRole,
           NULLIF(LTRIM(RTRIM(p.studentNumber)), '') AS localNum,
           NULLIF(LTRIM(RTRIM(p.stateID)), '')       AS stateNum,
           p.currentIdentityID
    FROM stu st
    JOIN Person p ON p.personID = st.personID
    WHERE st.rn = 1
    UNION ALL
    SELECT 'Staff', sf.personID, sf.schoolID, sf.schoolName, @endYear, NULL,
           sf.staffRole,
           NULLIF(LTRIM(RTRIM(p.staffNumber)), ''),
           NULLIF(LTRIM(RTRIM(p.staffStateID)), ''),
           p.currentIdentityID
    FROM staff sf
    JOIN Person p ON p.personID = sf.personID
    WHERE sf.rn = 1
)
SELECT d.personType AS [Person Type], d.localNum AS [Local Number], d.stateNum AS [State ID],
       i.lastName AS [Last Name], i.firstName AS [First Name],
       d.schoolID AS [School ID], d.schoolName AS [School], d.endYear AS [School Year],
       d.grade AS [Grade], d.staffRole AS [Staff Role],
       CASE
           WHEN d.stateNum IS NULL AND d.localNum IS NULL THEN 'No state ID and no local number'
           WHEN d.stateNum IS NULL THEN 'No state ID (Ed-Fi ID)'
           WHEN d.localNum IS NULL THEN 'No local number'
           ELSE 'State ID does not match local number'
       END AS [Issue]
FROM ids d
JOIN [Identity] i ON i.identityID = d.currentIdentityID
WHERE d.stateNum IS NULL OR d.localNum IS NULL OR d.stateNum <> d.localNum
ORDER BY [Person Type], [Issue], [School], [Last Name], [First Name];

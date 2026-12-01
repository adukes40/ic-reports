/* ======================================================================================
   #5  Courses missing SCED or CIP codes
   --------------------------------------------------------------------------------------
   Status:    Needs review
   Category:  Delaware DOE
   Type:      Validation · Priority 1 · Run BOY, semester
   Purpose:   Active courses with students rostered today that are missing a SCED code,
              CTE courses with no CIP code, and CTE courses whose State Defined Type
              (and optionally Course Level) is not set to CTE.
   Output:    One row per problem course and issue: school, course number and name,
              students rostered, State Defined Type and Course Level, current codes, issue
   Tables:    Calendar, School, Course, Section, Trial, Roster
   Params:    @endYear, @schoolID, @asOf, @cteSubjectAreas, @cteType, @cteLevel,
              @checkCourseLevel  (change them in the PARAMETERS block below)
   Check:     A course looks CTE when its SCED subject area is 10 to 21, it has a CIP
              code, or its State Defined Type is CTE. The Type and Course Level rules
              are NOT confirmed with DOE yet. @cteType and @cteLevel must match the
              stored code, not the screen label; check the Type and Course Level
              columns in the output and change them if CTE courses show another code.
              Set @checkCourseLevel = 0 if DOE does not require Course Level = CTE.
              A blank SCED passes if Course.stateCode is filled.
   --------------------------------------------------------------------------------------
   HOW TO USE: copy this whole file and paste it into IC's data extract tool.
   This header is a SQL comment, so it is ignored when the query runs.
   ====================================================================================== */
SET NOCOUNT ON;

-- ===== PARAMETERS ==========================================================
DECLARE @endYear  int = (SELECT TOP 1 endYear FROM SchoolYear WHERE active = 1);
DECLARE @schoolID int = NULL;   -- NULL = all schools
DECLARE @asOf     date = CONVERT(date, GETDATE());
DECLARE @cteSubjectAreas varchar(200) = '10,11,12,13,14,15,16,17,18,19,20,21';   -- SCED subject areas that are CTE, comma-separated
DECLARE @cteType  varchar(10) = 'CTE';   -- stored code for State Defined > Type = CTE
DECLARE @cteLevel varchar(10) = 'CTE';   -- stored code for State Defined > Course Level = CTE
DECLARE @checkCourseLevel bit = 1;       -- 1 = flag CTE courses whose Course Level is not CTE (unconfirmed rule)
-- ===========================================================================

WITH crs AS (
    SELECT co.courseID, co.number AS courseNumber, co.name AS courseName,
           co.stateCode, co.scedSubjectArea, co.scedCourseId, co.cipCode,
           co.type AS courseType, co.[level] AS courseLevel,
           c.schoolID, s.name AS schoolName, c.endYear,
           (SELECT COUNT(DISTINCT r.personID)
              FROM Section se
              JOIN Trial t  ON t.trialID = se.trialID AND t.active = 1
              JOIN Roster r ON r.sectionID = se.sectionID AND r.trialID = t.trialID
             WHERE se.courseID = co.courseID
               AND (r.startDate IS NULL OR r.startDate <= @asOf)
               AND (r.endDate IS NULL OR r.endDate >= @asOf)) AS studentCount
    FROM Course co
    JOIN Calendar c ON c.calendarID = co.calendarID
    JOIN School   s ON s.schoolID   = c.schoolID
    WHERE co.active = 1
      AND co.stateReportExclude = 0
      AND c.endYear = @endYear
      AND c.exclude = 0 AND s.exclude = 0
      AND (@schoolID IS NULL OR c.schoolID = @schoolID)
),
flags AS (
    SELECT crs.*,
           CASE WHEN crs.scedSubjectArea IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@cteSubjectAreas, ','))
                THEN 1 ELSE 0 END AS cteSced,
           CASE WHEN NULLIF(LTRIM(RTRIM(crs.cipCode)), '') IS NOT NULL THEN 1 ELSE 0 END AS hasCip,
           CASE WHEN LTRIM(RTRIM(crs.courseType)) = @cteType THEN 1 ELSE 0 END AS cteType,
           CASE WHEN LTRIM(RTRIM(crs.courseLevel)) = @cteLevel THEN 1 ELSE 0 END AS cteLevel
    FROM crs
    WHERE crs.studentCount > 0
)
SELECT f.schoolID AS [School ID], f.schoolName AS [School], f.endYear AS [School Year],
       f.courseNumber AS [Course Number], f.courseName AS [Course Name], f.studentCount AS [Student Count],
       f.courseType AS [Type], f.courseLevel AS [Course Level],
       f.stateCode AS [State Code], f.scedSubjectArea AS [SCED Subject Area], f.scedCourseId AS [SCED Course ID], f.cipCode AS [CIP Code],
       x.issue AS [Issue]
FROM flags f
CROSS APPLY (VALUES
    (CASE WHEN NULLIF(LTRIM(RTRIM(f.scedCourseId)), '') IS NULL
           AND NULLIF(LTRIM(RTRIM(f.stateCode)), '') IS NULL
          THEN 'No SCED course code' END),
    (CASE WHEN (f.cteSced = 1 OR f.cteType = 1) AND f.hasCip = 0
          THEN 'CTE course with no CIP code' END),
    (CASE WHEN (f.cteSced = 1 OR f.hasCip = 1) AND f.cteType = 0
          THEN 'Looks CTE (CTE SCED area or CIP code) but Type is not CTE' END),
    (CASE WHEN f.cteType = 1 AND f.cteSced = 0
          THEN 'Type is CTE but SCED subject area is not a CTE area' END),
    (CASE WHEN @checkCourseLevel = 1 AND (f.cteType = 1 OR f.hasCip = 1) AND f.cteLevel = 0
          THEN 'CTE course but Course Level is not CTE (rule unconfirmed)' END)
) x(issue)
WHERE x.issue IS NOT NULL
ORDER BY f.schoolName, x.issue, f.courseNumber;

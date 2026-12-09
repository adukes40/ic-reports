/* ======================================================================================
   #140  Homeroom roster with student details
   --------------------------------------------------------------------------------------
   Status:    Needs review
   Category:  Scheduling & courses
   Type:      List · Priority 2 · Run BOY, on demand
   Purpose:   Every active student at a school on @asOf with their homeroom teacher and
              room, date of birth, address, race, home language, and lunch and recess
              times, for classroom lists, emergency binders and lunch/recess planning.
   Output:    One row per student: homeroom teacher, room, grade, first and last name,
              birth date, address, race, home language, lunch and recess times
   Tables:    SchoolYear, Enrollment, Calendar, School, Person, Identity, Section, Trial,
              Room, Roster, SectionStaffHistory, SectionPlacement, Term, Period,
              PeriodSchedule, Course, HouseholdMember, HouseholdLocation, Address,
              CampusAttribute, CampusDictionary
   Params:    @endYear, @schoolID, @asOf  (change them in the PARAMETERS block below)
   Check:     Teacher and room come from the student's homeroom section
              (Section.homeroomSection = 1, or a course named like "homeroom", since
              the flag is often set on only some homerooms); students with no
              homeroom still list, blank. Teacher = primary teacher, current first.
              Address = current primary household (HouseholdMember.secondary = 0),
              physical address first. Race = Identity.raceEthnicityFed (federal rollup)
              and Language = Identity.homePrimaryLanguage, both decoded through
              CampusDictionary. IC has no lunch/recess field: times come from the
              student's sections on @asOf whose course or period name contains "lunch",
              "lnch" or "reces" (a combined "Lnch/Reces" period fills both); if none,
              from periods with that name in the student's period schedule (which can
              list every lunch the school has).
   --------------------------------------------------------------------------------------
   HOW TO USE: copy this whole file and paste it into IC's data extract tool.
   This header is a SQL comment, so it is ignored when the query runs.
   ====================================================================================== */

SET NOCOUNT ON;

-- ===== PARAMETERS ==========================================================
DECLARE @endYear  int  = (SELECT TOP 1 endYear FROM SchoolYear WHERE active = 1);
DECLARE @schoolID int  = 5;       -- school to list; NULL = all schools
DECLARE @asOf     date = CONVERT(date, GETDATE());
-- ===========================================================================

WITH act AS (   -- one active primary enrollment per student on @asOf
    SELECT e.personID, e.calendarID, e.structureID, c.schoolID, s.name AS schoolName, e.grade,
           ROW_NUMBER() OVER (PARTITION BY e.personID ORDER BY e.startDate DESC, e.enrollmentID DESC) AS rn
    FROM Enrollment e
    JOIN Calendar c ON c.calendarID = e.calendarID
    JOIN School   s ON s.schoolID   = c.schoolID
    WHERE c.endYear = @endYear
      AND c.exclude = 0 AND c.summerSchool = 0 AND s.exclude = 0
      AND (@schoolID IS NULL OR c.schoolID = @schoolID)
      AND e.serviceType = 'P' AND ISNULL(e.noShow, 0) = 0
      AND e.startDate <= @asOf AND (e.endDate IS NULL OR e.endDate >= @asOf)
),
sched AS (   -- the student's sections on @asOf, with period times
    SELECT r.personID, co.name AS courseName, pd.name AS periodName,
           CONVERT(varchar(5), pd.startTime, 108) + '-' + CONVERT(varchar(5), pd.endTime, 108) AS times
    FROM act a
    JOIN Trial t             ON t.calendarID   = a.calendarID AND t.active = 1
    JOIN Section se          ON se.trialID     = t.trialID
    JOIN Roster r            ON r.sectionID    = se.sectionID AND r.personID = a.personID
    JOIN Course co           ON co.courseID    = se.courseID
    JOIN SectionPlacement sp ON sp.sectionID   = se.sectionID
    JOIN Term tm             ON tm.termID      = sp.termID
    JOIN Period pd           ON pd.periodID    = sp.periodID
    WHERE a.rn = 1
      AND (r.startDate IS NULL OR r.startDate <= @asOf)
      AND (r.endDate IS NULL OR r.endDate >= @asOf)
      AND (tm.startDate IS NULL OR tm.startDate <= @asOf)
      AND (tm.endDate IS NULL OR tm.endDate >= @asOf)
)
SELECT a.schoolName AS [School], hr.teacher AS [Homeroom Teacher], hr.room AS [Room],
       a.grade AS [Grade], i.lastName AS [Last Name], i.firstName AS [First Name],
       CONVERT(varchar(10), i.birthdate, 101) AS [Birth Date],
       CONCAT_WS(' ', NULLIF(ad.number, ''), NULLIF(ad.prefix, ''), NULLIF(ad.street, ''),
                 NULLIF(ad.tag, ''), NULLIF(ad.dir, ''), NULLIF(ad.apt, '')) AS [Address],
       ad.city AS [City], ad.state AS [State], ad.zip AS [Zip],
       COALESCE(race.name, i.raceEthnicityFed) AS [Race],
       COALESCE(lang.name, i.homePrimaryLanguage) AS [Home Language],
       COALESCE(lunch.times, lunchSched.times) AS [Lunch],
       COALESCE(recess.times, recessSched.times) AS [Recess]
FROM act a
JOIN Person p     ON p.personID   = a.personID
JOIN [Identity] i ON i.identityID = p.currentIdentityID
OUTER APPLY (   -- homeroom section, its room and primary teacher on @asOf
    SELECT TOP 1 rm.name AS room, tch.teacher
    FROM Calendar hc
    JOIN Trial t     ON t.calendarID  = hc.calendarID AND t.active = 1
    JOIN Section se  ON se.trialID    = t.trialID
    JOIN Course hco  ON hco.courseID  = se.courseID
    JOIN Roster r    ON r.sectionID   = se.sectionID AND r.personID = a.personID
    LEFT JOIN Room rm ON rm.roomID    = se.roomID
    OUTER APPLY (SELECT TOP 1 CONCAT(ti.lastName, ', ', ti.firstName) AS teacher
                 FROM SectionStaffHistory ssh
                 JOIN Person tp     ON tp.personID   = ssh.personID
                 JOIN [Identity] ti ON ti.identityID = tp.currentIdentityID
                 WHERE ssh.sectionID = se.sectionID AND ssh.staffType = 'P'
                 ORDER BY CASE WHEN (ssh.startDate IS NULL OR ssh.startDate <= @asOf)
                                AND (ssh.endDate IS NULL OR ssh.endDate >= @asOf) THEN 0 ELSE 1 END,
                          ssh.historyID DESC) tch
    WHERE hc.schoolID = a.schoolID AND hc.endYear = @endYear
      AND (se.homeroomSection = 1 OR hco.name LIKE '%homeroom%')
      AND (r.endDate IS NULL OR r.endDate >= @asOf)
    ORDER BY ISNULL(se.homeroomSection, 0) DESC, r.startDate DESC
) hr
OUTER APPLY (   -- current primary household address, physical first
    SELECT TOP 1 adr.number, adr.prefix, adr.street, adr.tag, adr.dir, adr.apt, adr.city, adr.state, adr.zip
    FROM HouseholdMember hm
    JOIN HouseholdLocation hl ON hl.householdID = hm.householdID
    JOIN [Address] adr        ON adr.addressID  = hl.addressID
    WHERE hm.personID = a.personID
      AND ISNULL(hm.secondary, 0) = 0
      AND (hm.endDate IS NULL OR hm.endDate >= @asOf)
      AND (hl.endDate IS NULL OR hl.endDate >= @asOf)
    ORDER BY ISNULL(hl.physical, 0) DESC, ISNULL(hl.secondary, 0), adr.addressID DESC
) ad
OUTER APPLY (SELECT TOP 1 cd.name
             FROM CampusAttribute ca
             JOIN CampusDictionary cd ON cd.attributeID = ca.attributeID
             WHERE ca.object = 'Identity' AND ca.element = 'raceEthnicityFed'
               AND cd.code = i.raceEthnicityFed
             ORDER BY cd.active DESC, cd.dictionaryID) race
OUTER APPLY (SELECT TOP 1 cd.name
             FROM CampusAttribute ca
             JOIN CampusDictionary cd ON cd.attributeID = ca.attributeID
             WHERE ca.object = 'Identity' AND ca.element = 'homePrimaryLanguage'
               AND cd.code = i.homePrimaryLanguage
             ORDER BY cd.active DESC, cd.dictionaryID) lang
OUTER APPLY (SELECT STRING_AGG(x.times, '; ') WITHIN GROUP (ORDER BY x.times) AS times
             FROM (SELECT DISTINCT s.times FROM sched s
                   WHERE s.personID = a.personID
                     AND (s.courseName LIKE '%lunch%' OR s.periodName LIKE '%lunch%' OR s.periodName LIKE '%lnch%')) x) lunch
OUTER APPLY (SELECT STRING_AGG(x.times, '; ') WITHIN GROUP (ORDER BY x.times) AS times
             FROM (SELECT DISTINCT s.times FROM sched s
                   WHERE s.personID = a.personID
                     AND (s.courseName LIKE '%reces%' OR s.periodName LIKE '%reces%')) x) recess
OUTER APPLY (SELECT STRING_AGG(x.times, '; ') WITHIN GROUP (ORDER BY x.times) AS times
             FROM (SELECT DISTINCT pd.name + ' ' + CONVERT(varchar(5), pd.startTime, 108)
                                   + '-' + CONVERT(varchar(5), pd.endTime, 108) AS times
                   FROM PeriodSchedule ps
                   JOIN Period pd ON pd.periodScheduleID = ps.periodScheduleID
                   WHERE ps.structureID = a.structureID AND (pd.name LIKE '%lunch%' OR pd.name LIKE '%lnch%')) x) lunchSched
OUTER APPLY (SELECT STRING_AGG(x.times, '; ') WITHIN GROUP (ORDER BY x.times) AS times
             FROM (SELECT DISTINCT pd.name + ' ' + CONVERT(varchar(5), pd.startTime, 108)
                                   + '-' + CONVERT(varchar(5), pd.endTime, 108) AS times
                   FROM PeriodSchedule ps
                   JOIN Period pd ON pd.periodScheduleID = ps.periodScheduleID
                   WHERE ps.structureID = a.structureID AND pd.name LIKE '%reces%') x) recessSched
WHERE a.rn = 1
ORDER BY hr.teacher, a.grade, i.lastName, i.firstName;

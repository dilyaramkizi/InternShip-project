-- Applying failed with 42P17 (infinite recursion): applications policies read student_cvs/profiles, whose company
-- policies read applications. Both checks now go through SECURITY DEFINER functions, which skip RLS.
BEGIN;

-- 1) Student's own CV check, without RLS.
CREATE OR REPLACE FUNCTION public.i_have_cv() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.student_cvs WHERE user_id = auth.uid());
$$;

-- 2) "Has this student applied to my company?", without RLS (used by companies to read CVs and profiles).
CREATE OR REPLACE FUNCTION public.applied_to_my_company(student uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.applications a JOIN public.internships i ON i.id = a.internship_id
                 WHERE a.student_id = student AND public.is_company_member(i.company_id));
$$;

REVOKE ALL ON FUNCTION public.i_have_cv(), public.applied_to_my_company(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.i_have_cv(), public.applied_to_my_company(uuid) TO authenticated;

DROP POLICY IF EXISTS "Students apply with a CV to open internships" ON public.applications;
CREATE POLICY "Students apply with a CV to open internships" ON public.applications FOR INSERT TO authenticated
  WITH CHECK (student_id = auth.uid() AND status = 'Sent' AND public.my_role() = 'student'
    AND public.i_have_cv()
    AND EXISTS (SELECT 1 FROM public.internships i WHERE i.id = internship_id AND i.is_open));

DROP POLICY IF EXISTS "Companies read applicants' CVs" ON public.student_cvs;
CREATE POLICY "Companies read applicants' CVs" ON public.student_cvs FOR SELECT TO authenticated
  USING (public.applied_to_my_company(user_id));

DROP POLICY IF EXISTS "Companies read applicants' profiles" ON public.profiles;
CREATE POLICY "Companies read applicants' profiles" ON public.profiles FOR SELECT TO authenticated
  USING (public.applied_to_my_company(id));

COMMIT;


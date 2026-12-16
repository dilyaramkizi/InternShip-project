BEGIN;

-- Applying failed with 42P17 (infinite recursion): the applications INSERT policy read student_cvs, whose
-- "Companies read applicants' CVs" policy reads applications. Check the student's own CV without RLS instead.
CREATE OR REPLACE FUNCTION public.i_have_cv() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.student_cvs WHERE user_id = auth.uid());
$$;
REVOKE ALL ON FUNCTION public.i_have_cv() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.i_have_cv() TO authenticated;

DROP POLICY IF EXISTS "Students apply with a CV to open internships" ON public.applications;
CREATE POLICY "Students apply with a CV to open internships" ON public.applications FOR INSERT TO authenticated
  WITH CHECK (student_id = auth.uid() AND status = 'Sent' AND public.my_role() = 'student'
    AND public.i_have_cv()
    AND EXISTS (SELECT 1 FROM public.internships i WHERE i.id = internship_id AND i.is_open));

COMMIT;

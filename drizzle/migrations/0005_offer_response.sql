BEGIN;

-- Students answer an offer: Accepted (a match) or OfferDeclined. Only respond_to_offer() may set these,
-- so a company cannot accept on the student's behalf.
ALTER TABLE public.applications DROP CONSTRAINT IF EXISTS applications_status_check;
ALTER TABLE public.applications ADD CONSTRAINT applications_status_check
  CHECK (status IN ('Sent','Viewed','Interview','Offer','Declined','Accepted','OfferDeclined'));

CREATE OR REPLACE FUNCTION public.guard_student_decision() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF current_user = 'authenticated' THEN
    IF NEW.status IN ('Accepted','OfferDeclined') AND NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Only the student can answer an offer' USING ERRCODE = '42501';
    END IF;
    IF OLD.status IN ('Accepted','OfferDeclined') AND NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'The student has already answered this offer' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS applications_guard_student_decision ON public.applications;
CREATE TRIGGER applications_guard_student_decision BEFORE UPDATE ON public.applications
  FOR EACH ROW EXECUTE FUNCTION public.guard_student_decision();

-- Accepting fills a slot; when every slot is taken (an unknown slot count counts as one), the internship closes
-- and leaves the catalogue. Runs as the owner, so no RLS policy is involved (and none can recurse).
CREATE OR REPLACE FUNCTION public.respond_to_offer(app_id uuid, accept boolean) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_app public.applications%ROWTYPE;
  v_slots integer;
  v_taken integer;
BEGIN
  SELECT * INTO v_app FROM public.applications WHERE id = app_id FOR UPDATE;
  IF NOT FOUND OR v_app.student_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Application not found' USING ERRCODE = '42501';
  END IF;
  IF v_app.status <> 'Offer' THEN
    RAISE EXCEPTION 'There is no open offer on this application' USING ERRCODE = '22023';
  END IF;
  IF NOT accept THEN
    UPDATE public.applications SET status = 'OfferDeclined' WHERE id = app_id;
    RETURN 'OfferDeclined';
  END IF;
  SELECT coalesce(slots, 1) INTO v_slots FROM public.internships WHERE id = v_app.internship_id FOR UPDATE;
  SELECT count(*) INTO v_taken FROM public.applications
    WHERE internship_id = v_app.internship_id AND status = 'Accepted';
  IF v_taken >= v_slots THEN
    RAISE EXCEPTION 'All places on this internship are already taken' USING ERRCODE = 'P0001', HINT = 'slots_full';
  END IF;
  UPDATE public.applications SET status = 'Accepted' WHERE id = app_id;
  IF v_taken + 1 >= v_slots THEN
    UPDATE public.internships SET is_open = false WHERE id = v_app.internship_id;
  END IF;
  RETURN 'Accepted';
END $$;
REVOKE ALL ON FUNCTION public.respond_to_offer(uuid, boolean) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.respond_to_offer(uuid, boolean) TO authenticated;

-- A closed internship leaves the catalogue but stays visible to students who applied to it,
-- so "My applications" keeps its title. Checked without RLS to avoid a policy cycle.
CREATE OR REPLACE FUNCTION public.i_applied_to(iid uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.applications WHERE internship_id = iid AND student_id = auth.uid());
$$;
REVOKE ALL ON FUNCTION public.i_applied_to(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.i_applied_to(uuid) TO authenticated;
DROP POLICY IF EXISTS "Students browse open internships, members see their own" ON public.internships;
CREATE POLICY "Students browse open internships, members see their own" ON public.internships FOR SELECT TO authenticated
  USING (is_open OR public.is_company_member(company_id) OR public.i_applied_to(id));

COMMIT;

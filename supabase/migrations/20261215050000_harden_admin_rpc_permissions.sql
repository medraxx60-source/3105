-- Harden FireSiX administrator RPC permissions.
DROP FUNCTION IF EXISTS public.manage_admin_user(text, uuid, text, text);

CREATE OR REPLACE FUNCTION public.manage_admin_user(
  p_action text,
  p_user_id uuid DEFAULT NULL,
  p_email text DEFAULT NULL,
  p_role text DEFAULT NULL,
  p_admin uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  actor uuid := p_admin;
  actor_role text;
  target public.admin_users%rowtype;
  auth_email text;
  active_superadmins integer;
BEGIN
  SELECT role INTO actor_role
  FROM public.admin_users
  WHERE user_id = actor AND is_active = true;

  IF actor IS NULL OR actor_role IS DISTINCT FROM 'superadmin' THEN
    RAISE EXCEPTION 'superadmin_required' USING errcode = '42501';
  END IF;

  IF p_action = 'list' THEN
    RETURN coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'user_id', user_id, 'email', email, 'role', role,
        'is_active', is_active, 'created_at', created_at
      ) ORDER BY created_at DESC)
      FROM public.admin_users
    ), '[]'::jsonb);
  ELSIF p_action = 'add' THEN
    IF p_user_id IS NULL OR p_role NOT IN ('admin','superadmin') THEN
      RAISE EXCEPTION 'invalid_admin' USING errcode = '22023';
    END IF;
    SELECT email INTO auth_email FROM auth.users WHERE id = p_user_id;
    IF auth_email IS NULL THEN
      RAISE EXCEPTION 'auth_user_not_found' USING errcode = '22023';
    END IF;
    INSERT INTO public.admin_users(user_id,email,role,is_active,created_by)
    VALUES(p_user_id,coalesce(p_email,auth_email),p_role,true,actor)
    ON CONFLICT(user_id) DO UPDATE
      SET email=excluded.email, role=excluded.role, is_active=true;
    RETURN jsonb_build_object('success',true,'user_id',p_user_id);
  ELSIF p_action IN ('deactivate','activate','remove') THEN
    IF p_user_id IS NULL THEN RAISE EXCEPTION 'invalid_admin' USING errcode='22023'; END IF;
    SELECT * INTO target FROM public.admin_users WHERE user_id=p_user_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'admin_not_found' USING errcode='P0002'; END IF;
    IF target.role='superadmin' AND (p_action='deactivate' OR p_action='remove') THEN
      SELECT count(*) INTO active_superadmins FROM public.admin_users
      WHERE role='superadmin' AND is_active=true AND user_id<>p_user_id;
      IF active_superadmins=0 THEN
        RAISE EXCEPTION 'last_superadmin_protected' USING errcode='23514';
      END IF;
    END IF;
    IF p_action='deactivate' THEN
      UPDATE public.admin_users SET is_active=false,updated_at=now() WHERE user_id=p_user_id;
    ELSIF p_action='activate' THEN
      UPDATE public.admin_users SET is_active=true,updated_at=now() WHERE user_id=p_user_id;
    ELSE
      DELETE FROM public.admin_users WHERE user_id=p_user_id;
    END IF;
    RETURN jsonb_build_object('success',true,'user_id',p_user_id,'action',p_action);
  ELSE
    RAISE EXCEPTION 'invalid_action' USING errcode='22023';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.manage_admin_user(text, uuid, text, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.manage_admin_user(text, uuid, text, text, uuid) TO service_role;

GRANT SELECT ON TABLE public.admin_users TO authenticated;
DROP POLICY IF EXISTS admin_users_select_own ON public.admin_users;
CREATE POLICY admin_users_select_own
  ON public.admin_users
  FOR SELECT
  TO authenticated
  USING ((SELECT auth.uid()) = user_id);

CREATE OR REPLACE FUNCTION public.current_admin_role()
RETURNS text
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path TO ''
AS $function$
  SELECT au.role
  FROM public.admin_users au
  WHERE au.user_id = auth.uid()
    AND au.is_active = true
  LIMIT 1
$function$;

REVOKE ALL ON FUNCTION public.current_admin_role() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_admin_role() TO authenticated;

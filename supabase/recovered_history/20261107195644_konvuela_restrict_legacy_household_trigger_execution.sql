-- Prevent direct RPC execution of a trigger-only SECURITY DEFINER function.
-- PostgreSQL triggers invoke the function independently of client EXECUTE grants.
revoke execute on function public.handle_new_household() from public, anon, authenticated;

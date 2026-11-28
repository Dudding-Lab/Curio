-- PROPOSED ONLY. NOT DEPLOYED. No destructive production changes.
-- Only introduce after a verified backup, isolated staging rehearsal and
-- confirmation that all existing editing RPCs invoke a verified Save pathway.
--
-- Product contract: deliberate Save of accepted factual metadata verifies it.
-- An item INSERT via the existing create RPC is a Save. Background UPDATEs
-- must NOT automatically re-confirm facts into the global catalog.
-- The existing catalog processor already checks confirmed_item_updated_at
-- against the current item's updated_at, thereby skipping stale candidates.
--
-- No catalog data is copied locally. Contribution queue is private and
-- stores internal item/workspace references, never published user ownership.
--
-- Reuse the existing internal SECURITY DEFINER trigger function; change only
-- when it is invoked. Keep the previous trigger name for insert behavior.
drop trigger if exists enqueue_catalog_contribution on kovunela.items;

create trigger enqueue_catalog_contribution
after insert on kovunela.items
for each row
when (new.deleted_at is null)
execute function kovunela_catalog.enqueue_item_contribution();

-- A deletion must remove any existing candidate. Restore from deleted_at
-- to NULL does NOT automatically re-verify: the user must save/confirm again.
create trigger remove_catalog_contribution_on_soft_delete
after update of deleted_at on kovunela.items
for each row
when (new.deleted_at is not null)
execute function kovunela_catalog.enqueue_item_contribution();

comment on function kovunela_catalog.enqueue_item_contribution()
  is 'Called by intentional item INSERTs (Save) and soft-delete cleanup only. Subsequent metadata edits need a verified Save action invoking a dedicated guarded confirmation RPC.';

-- Staging acceptance checks:
-- 1. INSERT valid verified item -> one private catalog candidate.
-- 2. UPDATE title, attributes, category_id or template_version_id does not
--    refresh confirmed_at or confirmed_item_updated_at.
-- 3. UPDATE deleted_at to non-null removes candidate.
-- 4. UPDATE deleted_at back to null does NOT stage automatically.
-- 5. A future owner-authorized verified-update RPC explicitly calls the
--    existing private confirm routine in the same transaction as the update;
--    direct authenticated EXECUTE is currently NOT granted in production.
-- 6. The catalog processor skips stale or missing item versions.
-- 7. Verify re-applying this migration: no duplicate triggers appear.
--
-- Deployment caveat: existing queue rows cannot be retroactively certified
-- as a deliberate Save. Before release, review pending/review candidates and
-- choose a conservative re-verification/reset procedure in staging.

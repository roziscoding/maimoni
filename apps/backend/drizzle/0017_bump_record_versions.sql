-- Every update raises the record's version, whoever makes it: the API, Drizzle Studio or a foreign
-- key action. The mobile app sends the version it read with each edit, and a stale one is refused.
CREATE FUNCTION bump_version() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.version := OLD.version + 1;
  RETURN NEW;
END
$$;
--> statement-breakpoint
CREATE TRIGGER template_items_bump_version BEFORE UPDATE ON "template_items" FOR EACH ROW EXECUTE FUNCTION bump_version();--> statement-breakpoint
CREATE TRIGGER months_bump_version BEFORE UPDATE ON "months" FOR EACH ROW EXECUTE FUNCTION bump_version();--> statement-breakpoint
CREATE TRIGGER month_items_bump_version BEFORE UPDATE ON "month_items" FOR EACH ROW EXECUTE FUNCTION bump_version();--> statement-breakpoint
CREATE TRIGGER daily_spends_bump_version BEFORE UPDATE ON "daily_spends" FOR EACH ROW EXECUTE FUNCTION bump_version();

CREATE OR REPLACE FUNCTION public.printania_merge_by_id(old_arr jsonb, new_arr jsonb, excluded jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = public AS $$
  SELECT CASE
    WHEN jsonb_typeof(old_arr) IS DISTINCT FROM 'array' THEN new_arr
    WHEN jsonb_typeof(new_arr) IS DISTINCT FROM 'array' THEN old_arr
    ELSE new_arr || COALESCE((
      SELECT jsonb_agg(o)
      FROM jsonb_array_elements(old_arr) o
      WHERE jsonb_typeof(o) = 'object'
        AND o->>'id' IS NOT NULL
        AND o->>'id' NOT IN (SELECT n->>'id' FROM jsonb_array_elements(new_arr) n WHERE jsonb_typeof(n) = 'object' AND n->>'id' IS NOT NULL)
        AND o->>'id' NOT IN (SELECT x FROM jsonb_array_elements_text(COALESCE(excluded, '[]'::jsonb)) x)
    ), '[]'::jsonb)
  END
$$;

CREATE OR REPLACE FUNCTION public.app_store_guard()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  old_prot int := COALESCE((OLD.value->>'_protection')::int, 0);
  new_prot int := COALESCE((NEW.value->>'_protection')::int, 0);
  corb_ids jsonb;
BEGIN
  IF OLD.key <> 'printania_db' OR OLD.value IS NOT DISTINCT FROM NEW.value THEN
    RETURN NEW;
  END IF;
  -- Page ancienne (chargée avant la protection) : on refuse, rien n'est écrasé.
  IF new_prot < old_prot THEN
    RAISE EXCEPTION 'PRINTANIA_PAGE_ANCIENNE: actualisez la page avant d''enregistrer';
  END IF;
  -- Élèves : un élève déjà enregistré n'est retiré que s'il est passé par la Corbeille.
  SELECT COALESCE(jsonb_agg(c->'data'->>'id'), '[]'::jsonb) INTO corb_ids
  FROM jsonb_array_elements(CASE WHEN jsonb_typeof(NEW.value->'corbeille') = 'array' THEN NEW.value->'corbeille' ELSE '[]'::jsonb END) c
  WHERE c->'data'->>'id' IS NOT NULL;
  IF jsonb_typeof(OLD.value->'eleves') = 'array' THEN
    NEW.value := jsonb_set(NEW.value, '{eleves}', public.printania_merge_by_id(OLD.value->'eleves', COALESCE(NEW.value->'eleves', '[]'::jsonb), corb_ids));
  END IF;
  -- Paiements : un paiement n'est retiré que s'il a été supprimé volontairement.
  IF jsonb_typeof(OLD.value->'factures') = 'array' THEN
    NEW.value := jsonb_set(NEW.value, '{factures}', public.printania_merge_by_id(OLD.value->'factures', COALESCE(NEW.value->'factures', '[]'::jsonb), NEW.value->'facturesSupprimees'));
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS app_store_a_guard_trg ON public.app_store;
CREATE TRIGGER app_store_a_guard_trg BEFORE UPDATE ON public.app_store
FOR EACH ROW EXECUTE FUNCTION public.app_store_guard();
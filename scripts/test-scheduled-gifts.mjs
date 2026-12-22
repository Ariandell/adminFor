// Offline only. npm install --no-save --package-lock=false @electric-sql/pglite@0.6.3
// node scripts/test-scheduled-gifts.mjs
import { PGlite } from '@electric-sql/pglite';
import { readFileSync } from 'node:fs';
const db = new PGlite();
const files = new URL('../supabase/', import.meta.url);
const read = (name) => readFileSync(new URL(name, files), 'utf8').replaceAll('\r\n', '\n');
try {
  await db.exec(`
 create role anon;create role authenticated;create schema auth;create schema anglica_private;create schema cron;
 create function cron.schedule(text,text,text) returns integer language sql as $$select 1$$;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create function public.is_anglica_admin() returns boolean language sql stable as $$select current_setting('app.admin',true)='yes'$$;
 create table auth.users(id uuid primary key,created_at timestamptz,email_confirmed_at timestamptz,deleted_at timestamptz,banned_until timestamptz);
 create table public.achievements(id uuid primary key,is_active boolean,title text);
 create table public.user_achievements(user_id uuid,achievement_id uuid,primary key(user_id,achievement_id));
 create table public.login_weekly_gifts(week_start date primary key,xp integer,badge_id uuid);
 create table anglica_private.login_visits(user_id uuid,streak_days integer,visit_day date,reward_points integer);
 create table anglica_private.practice_pack_xp(user_id uuid,awarded_at timestamptz);
 create function anglica_private.weekly_bonus_before_packs(uuid,timestamptz,timestamptz) returns bigint language sql as $$select 0::bigint$$;
 create function anglica_private.auto_enter_weekly_ranking(uuid) returns void language sql as $$ select $$;
 create function anglica_private.bump_community_ranking(uuid) returns void language sql as $$ select $$;
 `);
  const mail = read('migrations/202612170002_inbox_and_moderation.sql');
  await db.exec(
    mail.slice(
      mail.indexOf('create table if not exists anglica_private.inbox_messages'),
      mail.indexOf('create unique index if not exists one_nickname_request'),
    ),
  );
  await db.exec(
    mail.slice(
      mail.indexOf('create table if not exists anglica_private.inbox_reads'),
      mail.indexOf('create or replace function public.inbox_admin'),
    ),
  );
  await db.exec(read('migrations/202612210003_reward_library.sql'));
  const shop = read('migrations/202612220001_spark_shop.sql');
  await db.exec(shop.slice(0, shop.indexOf('create function public.spark_shop')) + 'commit;');
  await db.exec(read('migrations/202612220004_scheduled_gifts.sql'));
  await db.exec(read('tests/scheduled_gifts_contract.sql'));
  console.log('Scheduled gifts contract PASS');
  await db.exec(
    read('migrations/202612220005_live_sparks.sql').replace(
      'alter publication supabase_realtime add table public.spark_wallet_versions;',
      '',
    ),
  );
  await db.exec(read('migrations/202612220006_mail_sparks.sql'));
  await db.exec(read('tests/inbox_sparks_contract.sql'));
  console.log('Mail sparks contract PASS');
  await db.exec(`
    create table anglica_private.community_cards(user_id uuid primary key, published boolean,
      alias text default 'test', public_id uuid default gen_random_uuid(), show_lessons boolean default false);
    create table public.user_lesson_completions(user_id uuid,first_completed_at timestamptz);
    create table anglica_private.daily_assignments(user_id uuid,reward_points integer,awarded_at timestamptz);
    create function anglica_private.community_card_json(anglica_private.community_cards) returns jsonb
      language sql as 'select jsonb_build_object()';
  `);
  await db.exec(read('migrations/202612220007_weekly_ranking_prizes.sql'));
  await db.exec(read('tests/ranking_prizes_contract.sql'));
  console.log('Ranking prizes contract PASS');
} catch (e) {
  console.error(
    e.message,
    e.where,
    e.detail,
    e.position,
    e.query?.slice(Math.max(0, Number(e.position) - 100), Number(e.position) + 50),
  );
  process.exitCode = 1;
} finally {
  await db.close();
}

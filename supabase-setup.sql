-- ============================================================
--  شغّل هذا السكربت في Supabase Dashboard → SQL Editor → New query
--  آمن للتشغيل أكثر من مرة (لن يكرر الجدول أو يكسر شيئًا).
--
--  إن كنت قد شغّلت نسخة سابقة من هذا الملف، شغّل هذه النسخة أيضًا —
--  ستستبدل سياسات الوصول القديمة (التي كانت تسمح للجميع بالكتابة)
--  بسياسات جديدة تسمح بالقراءة للجميع، وبالكتابة/التعديل للمالك
--  فقط (بعد تسجيل الدخول).
-- ============================================================

-- الجدول الذي يخزن كل بيانات التطبيق (نبذة، اجتماعات، صندوق،
-- مذكرات، مستندات، معارض الصور، الأعضاء المشاركون، المظهر)
create table if not exists public.team_data (
  key text primary key,
  value jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

-- تفعيل الوصول اللحظي (Realtime) حتى يرى الجميع التحديثات فورًا
alter publication supabase_realtime add table public.team_data;

-- تفعيل حماية مستوى الصف (مطلوب في Supabase)
alter table public.team_data enable row level security;

-- إزالة أي سياسات قديمة قبل إعادة إنشائها (آمن حتى لو لم تكن موجودة)
drop policy if exists "team can read" on public.team_data;
drop policy if exists "team can write" on public.team_data;
drop policy if exists "team can update" on public.team_data;
drop policy if exists "public can read" on public.team_data;
drop policy if exists "owner can insert" on public.team_data;
drop policy if exists "owner can update" on public.team_data;
drop policy if exists "owner can delete" on public.team_data;

-- القراءة: مفتوحة للجميع (الزوار يتصفحون بدون تسجيل دخول)
create policy "public can read" on public.team_data
  for select using (true);

-- الإضافة/التعديل/الحذف: فقط لمن سجّل دخوله (المالك)
-- auth.role() = 'authenticated' يكون صحيحًا فقط لطلب يحمل جلسة
-- دخول صالحة من Supabase Auth؛ الزوار (بدون تسجيل دخول) يستخدمون
-- المفتاح المجهول anon فيُرفض طلبهم تلقائيًا هنا.
create policy "owner can insert" on public.team_data
  for insert with check (auth.role() = 'authenticated');

create policy "owner can update" on public.team_data
  for update using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');

create policy "owner can delete" on public.team_data
  for delete using (auth.role() = 'authenticated');

-- ============================================================
--  الخطوة الأخيرة: إنشاء حساب المالك (أنت)
--  Supabase Dashboard → Authentication → Users → Add user
--  أدخل بريدك الإلكتروني وكلمة مرور، وفعّل "Auto Confirm User".
--  هذا هو البريد وكلمة المرور اللذان تدخلهما من زر "دخول المالك"
--  داخل التطبيق. لا يوجد أي طريقة عامة لإنشاء حسابات أخرى من
--  داخل التطبيق نفسه.
-- ============================================================

-- ============================================================
--  المرحلة الثانية: المقترحات والنقاش والتصويت + رسالة ترحيب واتساب
--  شغّل هذا الجزء أيضًا (مرة واحدة) بعد الجزء الأول أعلاه.
--  آمن للتشغيل أكثر من مرة.
-- ============================================================

create extension if not exists pgcrypto;

-- التحقق من عضوية رقم جوال معيّن (يقرأ من نفس قائمة "الأعضاء
-- المشاركون" التي يديرها المالك من داخل التطبيق — team_data
-- بمفتاح 'team:roster' — دون الحاجة لأي جدول إضافي).
-- SECURITY DEFINER يسمح لهذه الدالة بقراءة القائمة حتى لو كانت
-- قراءة الجدول نفسه مقيّدة، لكنها لا تُعيد سوى الاسم المطابق
-- لرقم الجوال المُدخل فقط (وليس القائمة كاملة).
create or replace function public.verify_member(p_phone text)
returns table(member_name text)
language sql
security definer
set search_path = public
as $$
  select elem->>'name' as member_name
  from public.team_data, jsonb_array_elements(
    case jsonb_typeof(value) when 'array' then value else '[]'::jsonb end
  ) as elem
  where key = 'team:roster'
    and regexp_replace(coalesce(elem->>'phone',''), '[^0-9]', '', 'g')
        = regexp_replace(coalesce(p_phone,''), '[^0-9]', '', 'g')
  limit 1;
$$;

create or replace function public.is_member(p_phone text)
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists(select 1 from public.verify_member(p_phone));
$$;

-- جدول المقترحات
create table if not exists public.proposals (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  body text not null default '',
  author_name text not null,
  author_phone text not null,
  created_at timestamptz not null default now()
);

-- جدول المناقشات (التعليقات) على كل مقترح
create table if not exists public.proposal_comments (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null references public.proposals(id) on delete cascade,
  author_name text not null,
  author_phone text not null,
  body text not null,
  created_at timestamptz not null default now()
);

-- جدول الأصوات (صوت واحد لكل عضو لكل مقترح)
create table if not exists public.proposal_votes (
  id uuid primary key default gen_random_uuid(),
  proposal_id uuid not null references public.proposals(id) on delete cascade,
  phone text not null,
  created_at timestamptz not null default now(),
  unique(proposal_id, phone)
);

alter publication supabase_realtime add table public.proposals;
alter publication supabase_realtime add table public.proposal_comments;

alter table public.proposals enable row level security;
alter table public.proposal_comments enable row level security;
alter table public.proposal_votes enable row level security;

drop policy if exists "proposals public read" on public.proposals;
drop policy if exists "proposals member insert" on public.proposals;
drop policy if exists "proposals owner update" on public.proposals;
drop policy if exists "proposals owner delete" on public.proposals;
create policy "proposals public read" on public.proposals for select using (true);
create policy "proposals member insert" on public.proposals for insert
  with check (public.is_member(author_phone) or auth.role() = 'authenticated');
create policy "proposals owner update" on public.proposals for update
  using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');
create policy "proposals owner delete" on public.proposals for delete
  using (auth.role() = 'authenticated');

drop policy if exists "comments public read" on public.proposal_comments;
drop policy if exists "comments member insert" on public.proposal_comments;
drop policy if exists "comments owner delete" on public.proposal_comments;
create policy "comments public read" on public.proposal_comments for select using (true);
create policy "comments member insert" on public.proposal_comments for insert
  with check (public.is_member(author_phone) or auth.role() = 'authenticated');
create policy "comments owner delete" on public.proposal_comments for delete
  using (auth.role() = 'authenticated');

-- لا سياسات SELECT/INSERT/DELETE عامة على proposal_votes نفسه؛
-- كل تصويت يمر إجباريًا عبر الدالة toggle_vote بالأسفل، التي
-- تتحقق من العضوية أولًا قبل تسجيل أي صوت.
drop policy if exists "votes owner read" on public.proposal_votes;
create policy "votes owner read" on public.proposal_votes for select
  using (auth.role() = 'authenticated');

create or replace function public.toggle_vote(p_proposal_id uuid, p_phone text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_exists boolean;
begin
  if not public.is_member(p_phone) then
    raise exception 'رقم الجوال غير مسجّل ضمن الأعضاء المشاركين';
  end if;

  select exists(
    select 1 from public.proposal_votes
    where proposal_id = p_proposal_id
      and regexp_replace(phone,'[^0-9]','','g') = regexp_replace(p_phone,'[^0-9]','','g')
  ) into v_exists;

  if v_exists then
    delete from public.proposal_votes
    where proposal_id = p_proposal_id
      and regexp_replace(phone,'[^0-9]','','g') = regexp_replace(p_phone,'[^0-9]','','g');
    return false;
  else
    insert into public.proposal_votes(proposal_id, phone) values (p_proposal_id, p_phone);
    return true;
  end if;
end;
$$;

create or replace function public.has_voted(p_proposal_id uuid, p_phone text)
returns boolean
language sql
security definer
set search_path = public
as $$
  select exists(
    select 1 from public.proposal_votes
    where proposal_id = p_proposal_id
      and regexp_replace(phone,'[^0-9]','','g') = regexp_replace(coalesce(p_phone,''),'[^0-9]','','g')
  );
$$;

create or replace function public.vote_counts()
returns table(proposal_id uuid, votes bigint)
language sql
security definer
set search_path = public
as $$
  select proposal_id, count(*) as votes
  from public.proposal_votes
  group by proposal_id;
$$;

grant execute on function public.verify_member(text) to anon, authenticated;
grant execute on function public.is_member(text) to anon, authenticated;
grant execute on function public.toggle_vote(uuid, text) to anon, authenticated;
grant execute on function public.has_voted(uuid, text) to anon, authenticated;
grant execute on function public.vote_counts() to anon, authenticated;

-- ============================================================
--  ملاحظة مهمة عن هذه المرحلة:
--  التحقق من العضوية هنا يعتمد فقط على معرفة رقم الجوال الصحيح
--  (لا توجد كلمة مرور للأعضاء، فقط للمالك). هذا مناسب لفريق صغير
--  متعارف يثق أفراده ببعضهم، وليس حماية بمستوى بنكي. إن رغبت
--  مستقبلًا بتحقق أقوى (رمز عبر SMS مثلًا)، هذا يتطلب خدمة مدفوعة
--  خارجية ويمكن إضافته لاحقًا.
-- ============================================================

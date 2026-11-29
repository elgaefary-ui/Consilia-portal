# Workroom — Supabase backend

منصة إدارة الشغل الداخلية للوكالة (مهام، مستندات، سبورات، فريق وصلاحيات) شغالة على **Supabase**:
تسجيل دخول بالإيميل والباسورد، قاعدة بيانات Postgres، صلاحيات على مستوى الصف (RLS)، تحديث لحظي، ومؤشرات المستخدمين على السبورة.

```
workroom-supabase/
├── supabase/
│   ├── config.toml                              إعدادات Supabase CLI
│   ├── migrations/20261128000000_workroom.sql   الجداول + الأدوار + RLS + التريجرز + Realtime
│   └── functions/
│       ├── invite-member/index.ts               دعوة عضو بالإيميل (للمدير فقط)
│       └── _shared/cors.ts
└── web/
    ├── index.html                               الواجهة كاملة (عربي/إنجليزي)
    └── config.js                                رابط المشروع والمفتاح العام
```

---

## التشغيل خطوة بخطوة

### 1) إنشاء المشروع
1. ادخل [supabase.com](https://supabase.com) واعمل مشروع جديد.
2. من **Project Settings → API** خد: `Project URL` و `anon public key`.

### 2) قاعدة البيانات
**الطريقة الأسهل:** افتح **SQL Editor** في لوحة Supabase، الصق محتوى
`supabase/migrations/20261128000000_workroom.sql` كله واضغط **Run**.

**أو بالـ CLI:**
```bash
npm i -g supabase
supabase login
supabase link --project-ref <PROJECT_REF>
supabase db push
```

### 3) إعدادات تسجيل الدخول
في **Authentication → URL Configuration**:
- **Site URL**: اللينك اللي هتنشر عليه الواجهة (مثلًا `https://workroom.youragency.com`).
- **Redirect URLs**: نفس اللينك (روابط الدعوة وتغيير الباسورد بترجع عليه).

في **Authentication → Providers → Email**: سيبه مفعّل. لو عايز تأكيد الإيميل عند التسجيل فعّل **Confirm email**.

> للإنتاج: اربط SMTP خاص بيك من **Authentication → Emails → SMTP Settings**. الإيميلات المجانية في Supabase ليها حد صغير في الساعة.
> وتقدر تعرّب رسائل الدعوة وتغيير الباسورد من **Email Templates**.

### 4) دالة الدعوة (Edge Function)
```bash
supabase functions deploy invite-member
supabase secrets set SITE_URL=https://workroom.youragency.com
# اختياري: قصر الطلبات على دومينك
supabase secrets set ALLOWED_ORIGIN=https://workroom.youragency.com
```
`SUPABASE_URL` و `SUPABASE_ANON_KEY` و `SUPABASE_SERVICE_ROLE_KEY` بيتحطوا تلقائيًا.

### 5) الواجهة
املأ `web/config.js`:
```js
window.WORKROOM_CONFIG = {
  supabaseUrl: "https://xxxx.supabase.co",
  supabaseAnonKey: "eyJhbGciOi...",
  siteUrl: "https://workroom.youragency.com"
};
```
وارفع فولدر `web/` على أي استضافة ملفات ثابتة: Netlify أو Vercel أو Cloudflare Pages أو أي سيرفر.
للتجربة على جهازك:
```bash
npx serve web -l 5173
```
لو سبت `config.js` فاضي، الواجهة بتفتح في **وضع المعاينة** ببيانات تجريبية.

### 6) أول دخول
1. افتح الموقع ← **إنشاء حساب**. **أول حساب يتسجل بيبقى مدير النظام (Admin) تلقائيًا.**
2. اضغط **ابدأ بقالب الوكالة** عشان تتضاف مسارات العمل والمساحات والحقول.
3. من صفحة **الفريق** ← **إضافة عضو**: اكتب الاسم والإيميل والدور. هيوصله إيميل دعوة يعمل منه الباسورد، ويدخل بدوره على طول.

---

## إزاي الدخول والصلاحيات شغالين

| الحالة | اللي بيحصل |
|---|---|
| أول حساب في المنصة | بيبقى **Admin** تلقائيًا |
| المدير أضاف إيميل الشخص من صفحة الفريق | الشخص بيوصله إيميل دعوة. أول ما يعمل الباسورد بيتربط بالكارت بتاعه وياخد دوره |
| حد سجّل بنفسه وإيميله مش في الفريق | بيتعمله **طلب دخول** وبيستنى. المدير بيوافق ويختار الدور، أو يرفض |
| المدير غيّر دور حد | البيانات اللي يقدر يشوفها بتتحدّث عنده فورًا |

### جدول الصلاحيات (بيتطبق في قاعدة البيانات نفسها، مش في الواجهة بس)

| الصلاحية | Admin | Manager | Member | Client |
|---|:-:|:-:|:-:|:-:|
| إدارة الأعضاء والأدوار وطلبات الدخول | ✓ | | | |
| مسارات العمل والحقول المخصصة | ✓ | ✓ | | |
| إنشاء وتعديل المساحات والمشاريع | ✓ | ✓ | | |
| إنشاء المهام وتعديلها، وتتبع الوقت | ✓ | ✓ | ✓ | |
| حذف المهام | ✓ | ✓ | | |
| كتابة المستندات (Wiki) | ✓ | ✓ | ✓ | |
| حذف المستندات | ✓ | ✓ | | |
| تعديل السبورات | ✓ | ✓ | ✓ | |
| التعليق | ✓ | ✓ | ✓ | ✓ |
| المشاهدة | الكل | الكل | الكل | المساحات المحددة له بس |

حاجات إضافية بتتحقق على السيرفر:
- العميل بيشوف بس المساحات اللي متحددة في الكارت بتاعه، ومهامها وتعليقاتها.
- مفيش حد يقدر يكتب تعليق أو سجل نشاط باسم حد تاني.
- محدش غير الـ Admin يقدر يغيّر دوره أو دور غيره.
- الزوار غير المسجلين (anon) ممنوعين من كل الجداول.

---

## قاعدة البيانات

كل جدول فيه `id` و `data jsonb`، وده نفس الشكل اللي الواجهة بتقرأه وتكتبه. وكمان أعمدة مولّدة من `data` ومفهرسة، بتستخدمها العلاقات والصلاحيات.
بالشكل ده الحقول المخصصة وصفحات المهام وعناصر السبورة بتفضل مرنة، وفي نفس الوقت كل الصلاحيات متطبقة في Postgres.

| الجدول | المحتوى | أعمدة مولّدة |
|---|---|---|
| `profiles` | الاسم والإيميل لكل حساب | — |
| `members` | الأعضاء: الدور والإيميل والمساحات | `uid`, `email`, `role` |
| `requests` | طلبات الدخول (المفتاح = user id) | — |
| `spaces` / `projects` | المساحات والمشاريع | `space_id` |
| `tasks` | المهام: المهام الفرعية والحقول والصفحة والوقت | `project_id`, `parent_id`, `status`, `due` |
| `comments` | التعليقات (`task_id` + `id`) | `author` |
| `activity` | سجل النشاط (إضافة فقط) | `task_id`, `project_id`, `actor` |
| `workflows` / `fields` | مسارات العمل والحقول المخصصة | — |
| `pages` | مستندات الـ Wiki | `parent_id` |
| `boards` / `board_items` | السبورات وعناصرها | — |

**دوال مهمة:**
- `wr_role()`: دور المستخدم الحالي.
- `wr_can('task.edit')`: هل المستخدم الحالي عنده الصلاحية دي.
- `wr_patch(table, id, patch, parent)`: تعديل جزئي بدمج عميق، والـ RLS متطبق عليه.

**التريجرز:**
- **عند التسجيل:** بيتعمل profile للحساب، وبعدها حاجة من التلاتة دول: يتربط بكارت عضو موجود بنفس الإيميل، أو يبقى Admin لو هو أول حساب، أو يتعمله طلب دخول.
- **عند إضافة عضو بإيميل حساب موجود:** الحساب بيتربط بالكارت، وطلب الدخول بيتمسح.

**التحديث اللحظي:** كل الجداول مضافة لـ `supabase_realtime`. مؤشرات السبورة شغالة بـ Realtime Presence.

### استدعاء دالة الدعوة من أي مكان
```bash
curl -X POST "$SUPABASE_URL/functions/v1/invite-member" \
  -H "Authorization: Bearer <ADMIN_ACCESS_TOKEN>" \
  -H "Content-Type: application/json" \
  -d '{"email":"sara@agency.com","name":"Sara","role":"manager","title":"Creative director"}'
```

---

## ملاحظات
- الـ `anon key` آمن إنه يبقى في المتصفح لأن كل جدول عليه RLS. **مفتاح `service_role` ماينفعش يتحط في الواجهة أبدًا.**
- لو عايز تعمل Admin تاني يدويًا من SQL Editor:
  ```sql
  update members set data = data || '{"role":"admin"}' where email = 'someone@agency.com';
  ```
- النسخ الاحتياطي: Supabase بيعمل نسخ يومية في الخطط المدفوعة. أو استخدم `supabase db dump`.

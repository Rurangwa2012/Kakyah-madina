// Phase 3C (security, setup and release readiness). English, Arabic and Malay side by side;
// tests/unit/i18n.test.ts fails if a key is missing in any language.

const en = {
  mfa: {
    factors: "Authenticator apps on this account: {count}",
    addBackup: "Add a backup authenticator (second phone)",
    backupHint: "Keep a second device so you can still sign in if a phone is lost. Recovery without one needs the documented owner procedure.",
    readiness: "Two-factor readiness",
    readinessHint: "Everyone who holds sensitive powers. Switch on the requirement only when each of them has an authenticator.",
    person: "Person",
    powers: "Sensitive powers",
    devices: "Authenticators",
    missing: "Not set up",
    ready: "Set up",
    scope: "Scope",
    groupWide: "Whole group",
    business: "Business",
  },
  audit: {
    title: "Audit log integrity",
    hint: "Every activity entry is chained to the previous one. Recalculating the chain shows whether any entry was changed or removed.",
    verify: "Verify the audit log",
    ok: "Intact: {chained} chained entries and {legacy} earlier entries match.",
    broken: "Changed entry detected at position {seq}. Report this to the owner immediately.",
    legacyBroken: "Entries written before the chain started no longer match their seal.",
  },
};

type Shape<T> = { [K in keyof T]: T[K] extends string ? string : Shape<T[K]> };

const ar: Shape<typeof en> = {
  mfa: {
    factors: "تطبيقات المصادقة على هذا الحساب: {count}",
    addBackup: "إضافة تطبيق مصادقة احتياطي (هاتف ثانٍ)",
    backupHint: "احتفظ بجهاز ثانٍ لتتمكن من تسجيل الدخول إذا فُقد الهاتف. الاسترداد بدونه يتطلب إجراء المالك الموثق.",
    readiness: "جاهزية التحقق بخطوتين",
    readinessHint: "كل من يملك صلاحيات حساسة. فعّل الإلزام فقط عندما يكون لدى كل منهم تطبيق مصادقة.",
    person: "الشخص",
    powers: "الصلاحيات الحساسة",
    devices: "تطبيقات المصادقة",
    missing: "غير مُعد",
    ready: "مُعد",
    scope: "النطاق",
    groupWide: "المجموعة كاملة",
    business: "نشاط تجاري",
  },
  audit: {
    title: "سلامة سجل النشاط",
    hint: "كل إدخال في سجل النشاط مرتبط بالإدخال السابق. إعادة حساب السلسلة تُظهر ما إذا تم تغيير أي إدخال أو حذفه.",
    verify: "التحقق من سجل النشاط",
    ok: "سليم: {chained} إدخالاً مرتبطاً و{legacy} إدخالاً سابقاً متطابقة.",
    broken: "تم اكتشاف إدخال مُعدّل في الموضع {seq}. أبلغ المالك فوراً.",
    legacyBroken: "الإدخالات المكتوبة قبل بدء السلسلة لم تعد تطابق ختمها.",
  },
};

const ms: Shape<typeof en> = {
  mfa: {
    factors: "Aplikasi pengesah pada akaun ini: {count}",
    addBackup: "Tambah pengesah sandaran (telefon kedua)",
    backupHint: "Simpan peranti kedua supaya anda masih boleh log masuk jika telefon hilang. Pemulihan tanpanya memerlukan prosedur pemilik yang didokumenkan.",
    readiness: "Kesediaan dua faktor",
    readinessHint: "Semua orang yang memegang kuasa sensitif. Hidupkan keperluan hanya apabila setiap daripada mereka mempunyai pengesah.",
    person: "Orang",
    powers: "Kuasa sensitif",
    devices: "Pengesah",
    missing: "Belum disediakan",
    ready: "Disediakan",
    scope: "Skop",
    groupWide: "Seluruh kumpulan",
    business: "Perniagaan",
  },
  audit: {
    title: "Integriti log aktiviti",
    hint: "Setiap entri aktiviti dirantai kepada entri sebelumnya. Mengira semula rantaian menunjukkan sama ada mana-mana entri telah diubah atau dibuang.",
    verify: "Sahkan log aktiviti",
    ok: "Utuh: {chained} entri berantai dan {legacy} entri terdahulu sepadan.",
    broken: "Entri yang diubah dikesan pada kedudukan {seq}. Laporkan kepada pemilik dengan segera.",
    legacyBroken: "Entri yang ditulis sebelum rantaian bermula tidak lagi sepadan dengan meterainya.",
  },
};

type Tree = { [key: string]: string | Tree };
export const releaseMessages: { en: Tree; ar: Tree; ms: Tree } = { en, ar, ms };

// Refuses to continue unless the staging secrets clearly point at a project that is NOT production.
// Prints only host names (never keys or passwords).
const env = process.env;
const problems = [];
const productionHost = (env.KAKYAH_PRODUCTION_SUPABASE_HOST ?? "").trim().toLowerCase();
const productionRef = productionHost.split(".")[0];
if (!productionHost || !productionRef) problems.push("Repository variable KAKYAH_PRODUCTION_SUPABASE_HOST is missing");

let stagingHost = "";
try {
  stagingHost = new URL(env.KAKYAH_TEST_SUPABASE_URL ?? "").hostname.toLowerCase();
} catch {
  problems.push("Secret STAGING_SUPABASE_URL is missing or not a URL");
}
if (stagingHost && productionHost && stagingHost === productionHost) problems.push("STAGING_SUPABASE_URL is the production project");

const dbUrl = env.STAGING_DB_URL ?? "";
if (!dbUrl) problems.push("Secret STAGING_DB_URL is missing");
if (dbUrl && productionRef && dbUrl.toLowerCase().includes(productionRef)) problems.push("STAGING_DB_URL contains the production project reference");
const stagingRef = stagingHost.split(".")[0];
if (dbUrl && stagingRef && !dbUrl.toLowerCase().includes(stagingRef)) {
  problems.push("STAGING_DB_URL does not belong to the same project as STAGING_SUPABASE_URL");
}
for (const name of ["KAKYAH_TEST_ANON_KEY", "KAKYAH_TEST_SERVICE_KEY"]) {
  if (!env[name]) problems.push(`Secret for ${name} is missing`);
}

if (problems.length > 0) {
  console.error("Staging guard refused:\n- " + problems.join("\n- "));
  process.exit(1);
}
console.log(`Staging guard ok: staging ${stagingHost}, production ${productionHost} (different).`);

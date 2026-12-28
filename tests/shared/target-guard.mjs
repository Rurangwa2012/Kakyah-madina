// Decides where the automated suites may write synthetic data.
// Local Supabase (127.0.0.1 / localhost) is always allowed. A remote target is allowed only when
//   KAKYAH_TEST_TARGET=staging and KAKYAH_PRODUCTION_SUPABASE_HOST names the production host,
// and no URL points at that host. The database marker (app_environment = local | staging) is
// checked separately by every suite before it writes anything.
const LOCAL = new Set(["127.0.0.1", "localhost"]);

export function targetProblems(urls, env = process.env) {
  const problems = [];
  const remote = [];
  for (const value of urls.filter(Boolean)) {
    let host;
    try {
      host = new URL(value).hostname.toLowerCase();
    } catch {
      problems.push(`Not a valid URL: ${value}`);
      continue;
    }
    if (!LOCAL.has(host)) remote.push(host);
  }
  if (remote.length === 0) return problems;
  const production = (env.KAKYAH_PRODUCTION_SUPABASE_HOST ?? "").trim().toLowerCase();
  if ((env.KAKYAH_TEST_TARGET ?? "").trim() !== "staging") {
    problems.push(`Refusing non-local host ${remote[0]} (set KAKYAH_TEST_TARGET=staging for a staging project)`);
  } else if (!production) {
    problems.push("Set KAKYAH_PRODUCTION_SUPABASE_HOST so a staging run can prove it is not production");
  } else if (remote.includes(production)) {
    problems.push(`Refusing to test against the production Supabase host ${production}`);
  }
  return problems;
}

export function assertTestTarget(urls, env = process.env) {
  const problems = targetProblems(urls, env);
  if (problems.length > 0) throw new Error(problems.join("; "));
}

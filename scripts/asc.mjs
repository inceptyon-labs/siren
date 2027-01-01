#!/usr/bin/env node
// App Store Connect steps for Siren, through the API key in .asc.local. Read-only except `testflight` and `release`.
//
//   asc.mjs check
//     Looks the app up by bundle ID and says whether the record exists. Exits 1 when it doesn't.
//   asc.mjs testflight <build> <what-to-test.txt>
//     Waits for the iOS build (tvOS with ASC_PLATFORMS=TV_OS) with this build number to finish processing (turning off
//     tester emails for it as soon as it appears), sets "What to Test" on it,
//     and makes sure the internal group "Inceptyon" exists with every build, so internal testers get each new build.
//     The build also goes to the external group "External" and into Beta App Review, which uses the Test Information
//     and review details already set in TestFlight.
//   asc.mjs release <version> <build> <whats-new.txt>
//     Finds or creates the version, attaches the build, sets What's New (on iOS, also the description and keywords
//     from docs/app-store/, when they're there), and submits it for review, released automatically on approval.
//     The first version only gets its build: it goes in from the version page, with the in-app purchases added there,
//     and the command exits 3.
//     While another version is still in review or waiting to be released, App Store Connect won't take a new one, so
//     this stops (exit 4) with the command to run once that version is out.
import fs from "node:fs";
import os from "node:os";
import crypto from "node:crypto";
import path from "node:path";

const BUNDLE_ID = "com.inceptyon.siren";
const GROUP = "Inceptyon";
const EXTERNAL = "External";
// ASC_PLATFORMS=TV_OS for the Apple TV build (scripts/deploy.sh --tv).
const PLATFORMS = (process.env.ASC_PLATFORMS ?? "IOS").split(",");
const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");

function fail(message) {
  console.error(`asc: ${message}`);
  process.exit(1);
}

// .asc.local holds the xcodebuild flags for the key; read the same three values from it.
const flags = fs.existsSync(path.join(root, ".asc.local")) ? fs.readFileSync(path.join(root, ".asc.local"), "utf8") : fail(".asc.local not found");
const flag = (name) => flags.match(new RegExp(`-${name}\\s+(\\S+)`))?.[1] ?? fail(`.asc.local has no -${name}`);
const keyPath = flag("authenticationKeyPath").replace(/^~/, os.homedir());
const key = fs.existsSync(keyPath) ? fs.readFileSync(keyPath, "utf8") : fail(`API key not found at ${keyPath}`);
const keyID = flag("authenticationKeyID");
const issuer = flag("authenticationKeyIssuerID");

function token() {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const head = b64({ alg: "ES256", kid: keyID, typ: "JWT" });
  const body = b64({ iss: issuer, iat: now, exp: now + 1100, aud: "appstoreconnect-v1" });
  const sig = crypto.sign("sha256", Buffer.from(`${head}.${body}`), { key, dsaEncoding: "ieee-p1363" }).toString("base64url");
  return `${head}.${body}.${sig}`;
}

async function api(method, route, data) {
  const r = await fetch(`https://api.appstoreconnect.apple.com/${route}`, {
    method,
    headers: { authorization: `Bearer ${token()}`, "content-type": "application/json" },
    body: data ? JSON.stringify({ data }) : undefined,
  });
  const text = await r.text();
  const json = text ? JSON.parse(text) : {};
  if (!r.ok) throw new Error(`${method} ${route}: ${r.status} ${json.errors?.map((e) => e.detail ?? e.title).join("; ")}`);
  return json;
}

const findApp = async () => (await api("GET", `v1/apps?filter[bundleId]=${BUNDLE_ID}`)).data[0];
const missing = `no App Store Connect app for ${BUNDLE_ID}. Create it first: Apps > + > New App, platform iOS, bundle ID ${BUNDLE_ID}.`;
const notes = (file) => fs.readFileSync(file, "utf8").trim().slice(0, 4000);

// The iOS listing text kept in docs/app-store/ (gitignored). It can only change along with a new version.
function listing() {
  const files = { description: "description.txt", keywords: "keywords.txt" };
  const found = Object.entries(files).map(([field, file]) => [field, path.join(root, "docs/app-store", file)]).filter(([, file]) => fs.existsSync(file));
  return Object.fromEntries(found.map(([field, file]) => [field, fs.readFileSync(file, "utf8").trim()]));
}

// Testers aren't emailed about new builds: each one is set not to notify as soon as it appears,
// before processing makes it available.
async function quiet(b) {
  const detail = (await api("GET", `v1/builds/${b.id}/buildBetaDetail`)).data;
  if (detail.attributes.autoNotifyEnabled === false) return;
  await api("PATCH", `v1/buildBetaDetails/${detail.id}`, { type: "buildBetaDetails", id: detail.id, attributes: { autoNotifyEnabled: false } });
}

// Processing usually takes 5 to 30 minutes.
async function processed(app, build, platform) {
  let quieted = false;
  for (let i = 0; i < 90; i++) {
    const b = (await api("GET", `v1/builds?filter[app]=${app.id}&filter[version]=${build}&filter[preReleaseVersion.platform]=${platform}&limit=1`)).data[0];
    if (b && !quieted) {
      await quiet(b);
      quieted = true;
    }
    const state = b?.attributes.processingState;
    if (state === "VALID") return b;
    if (state && state !== "PROCESSING") fail(`${platform} build ${build} is ${state}`);
    if (i % 5 === 0) console.log(`asc: ${platform} build ${build} ${b ? "is processing" : "hasn't appeared yet"}...`);
    await new Promise((r) => setTimeout(r, 20000));
  }
  fail(`${platform} build ${build} still not processed after 30 minutes; run this step again later`);
}

async function check() {
  const app = await findApp();
  if (!app) fail(missing);
  console.log(`asc: found "${app.attributes.name}" (${BUNDLE_ID}), app ${app.id}`);
}

async function testflight(build, file) {
  const app = (await findApp()) ?? fail(missing);
  const whatsNew = notes(file);
  for (const platform of PLATFORMS) {
    const b = await processed(app, build, platform);
    const loc = (await api("GET", `v1/builds/${b.id}/betaBuildLocalizations`)).data.find((l) => l.attributes.locale === "en-US");
    if (loc) await api("PATCH", `v1/betaBuildLocalizations/${loc.id}`, { type: "betaBuildLocalizations", id: loc.id, attributes: { whatsNew } });
    else await api("POST", "v1/betaBuildLocalizations", { type: "betaBuildLocalizations", attributes: { locale: "en-US", whatsNew },
      relationships: { build: { data: { type: "builds", id: b.id } } } });
    console.log(`asc: What to Test set on ${platform} build ${build}`);
  }

  let group = (await api("GET", `v1/betaGroups?filter[app]=${app.id}&filter[name]=${GROUP}`)).data[0];
  group ??= (await api("POST", "v1/betaGroups", { type: "betaGroups", attributes: { name: GROUP, isInternalGroup: true, hasAccessToAllBuilds: true },
    relationships: { app: { data: { type: "apps", id: app.id } } } })).data;
  const testers = (await api("GET", `v1/betaGroups/${group.id}/betaTesters?limit=100`)).data;
  console.log(`asc: internal group "${GROUP}" has ${testers.length} tester${testers.length === 1 ? "" : "s"}, and gets every build`);
  if (!testers.length) console.log("asc: add App Store Connect users to it in TestFlight to get the build on their devices");

  // External testers get a build once Beta App Review passes it. A failure here only warns: the build is already up.
  const external = (await api("GET", `v1/betaGroups?filter[app]=${app.id}&filter[name]=${EXTERNAL}`)).data[0];
  if (!external) return console.log(`asc: no "${EXTERNAL}" group, so no external testing`);
  for (const platform of PLATFORMS) {
    try {
      const b = await processed(app, build, platform);
      await api("POST", `v1/betaGroups/${external.id}/relationships/builds`, [{ type: "builds", id: b.id }]);
      const state = (await api("GET", `v1/builds/${b.id}/buildBetaDetail`)).data.attributes.externalBuildState;
      if (state === "READY_FOR_BETA_SUBMISSION")
        await api("POST", "v1/betaAppReviewSubmissions", { type: "betaAppReviewSubmissions", relationships: { build: { data: { type: "builds", id: b.id } } } });
      const now = (await api("GET", `v1/builds/${b.id}/buildBetaDetail`)).data.attributes.externalBuildState;
      console.log(`asc: ${platform} build ${build} added to "${EXTERNAL}" (${now})`);
    } catch (e) {
      console.log(`asc: ⚠ ${platform} build ${build} not sent to "${EXTERNAL}": ${e.message}`);
    }
  }
}

// Versions past review and release; any other version holds up a new one.
const OUT = ["READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE"];

async function release(version, build, file) {
  const app = (await findApp()) ?? fail(missing);
  const whatsNew = notes(file);
  let first = false;
  for (const platform of PLATFORMS) {
    const b = await processed(app, build, platform);
    const versions = (await api("GET", `v1/apps/${app.id}/appStoreVersions?filter[platform]=${platform}&limit=50`)).data;
    let v = versions.find((x) => x.attributes.versionString === version);
    const pending = !v && versions.find((x) => !OUT.includes(x.attributes.appStoreState));
    if (pending) {
      const state = pending.attributes.appStoreState.toLowerCase().replaceAll("_", " ");
      console.log(`asc: ${platform} ${pending.attributes.versionString} is ${state}, and App Store Connect takes one version at a time.`);
      console.log(`asc: build ${build} is uploaded and on TestFlight. Once ${pending.attributes.versionString} is out, submit ${version} with:`);
      console.log(`asc:   ASC_PLATFORMS=${platform} node scripts/asc.mjs release ${version} ${build} ${file}`);
      process.exit(4);
    }
    v ??= (await api("POST", "v1/appStoreVersions", { type: "appStoreVersions", attributes: { platform, versionString: version, releaseType: "AFTER_APPROVAL" },
      relationships: { app: { data: { type: "apps", id: app.id } } } })).data;
    await api("PATCH", `v1/appStoreVersions/${v.id}/relationships/build`, { type: "builds", id: b.id });
    console.log(`asc: ${platform} ${version} uses build ${build}`);

    // The first version has no What's New, and its in-app purchases go with it from the version page.
    if (!versions.some((x) => x.id !== v.id)) {
      first = true;
      continue;
    }
    const loc = (await api("GET", `v1/appStoreVersions/${v.id}/appStoreVersionLocalizations`)).data.find((l) => l.attributes.locale === "en-US");
    await api("PATCH", `v1/appStoreVersionLocalizations/${loc.id}`, { type: "appStoreVersionLocalizations", id: loc.id,
      attributes: { whatsNew, ...(platform === "IOS" ? listing() : {}) } });
    await api("PATCH", `v1/appStoreVersions/${v.id}`, { type: "appStoreVersions", id: v.id, attributes: { releaseType: "AFTER_APPROVAL" } });

    const open = (await api("GET", `v1/reviewSubmissions?filter[app]=${app.id}&filter[platform]=${platform}&filter[state]=READY_FOR_REVIEW`)).data[0];
    const sub = open ?? (await api("POST", "v1/reviewSubmissions", { type: "reviewSubmissions", attributes: { platform },
      relationships: { app: { data: { type: "apps", id: app.id } } } })).data;
    const items = (await api("GET", `v1/reviewSubmissions/${sub.id}/items?include=appStoreVersion`)).data;
    if (!items.some((i) => i.relationships?.appStoreVersion?.data?.id === v.id))
      await api("POST", "v1/reviewSubmissionItems", { type: "reviewSubmissionItems",
        relationships: { reviewSubmission: { data: { type: "reviewSubmissions", id: sub.id } }, appStoreVersion: { data: { type: "appStoreVersions", id: v.id } } } });
    await api("PATCH", `v1/reviewSubmissions/${sub.id}`, { type: "reviewSubmissions", id: sub.id, attributes: { submitted: true } });
    console.log(`asc: ${platform} ${version} (${build}) submitted for review; it releases on approval`);
  }
  if (first) {
    console.log(`asc: ${version} is the first version. Submit both platforms from App Store Connect, with the in-app purchases added on the version page.`);
    process.exit(3);
  }
}

const [cmd, ...args] = process.argv.slice(2);
if (cmd === "check" && args.length === 0) await check();
else if (cmd === "testflight" && args.length === 2) await testflight(...args);
else if (cmd === "release" && args.length === 3) await release(...args);
else fail("usage: asc.mjs check | testflight <build> <what-to-test.txt> | release <version> <build> <whats-new.txt>");

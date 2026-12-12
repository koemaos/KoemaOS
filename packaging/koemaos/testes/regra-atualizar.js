// A regra de atualizar o sistema num polkit de mentira: node testes/regra-atualizar.js
const assert = require("assert");
const fs = require("fs");
const path = require("path");

const rules = [];
const polkit = { Result: { YES: "yes", NO: "no", AUTH_ADMIN_KEEP: "auth_admin_keep" }, addRule: (rule) => rules.push(rule) };
new Function("polkit", fs.readFileSync(path.join(__dirname, "..", "60-koemaos-packagekit.rules"), "utf8"))(polkit);
assert.strictEqual(rules.length, 1);

const decide = (id, { active = true, local = true, groups = ["wheel"] } = {}) =>
    rules[0]({ id }, { active, local, isInGroup: (group) => groups.includes(group) });

for (const id of ["system-update", "trigger-offline-update", "system-network-proxy-configure"]) {
    const action = `org.freedesktop.packagekit.${id}`;
    assert.strictEqual(decide(action, { groups: ["users"] }), "auth_admin_keep", `${action}: fora do wheel`);
    assert.strictEqual(decide(action, { groups: [] }), "auth_admin_keep", `${action}: sem grupo`);
    assert.strictEqual(decide(action), undefined, `${action}: o wheel segue o padrão`);
}
for (const action of [
    "org.freedesktop.packagekit.system-sources-refresh",
    "org.freedesktop.packagekit.package-install",
    "org.freedesktop.timedate1.set-time",
    "org.freedesktop.packagekit.system-update.x",
]) {
    assert.strictEqual(decide(action, { groups: ["users"] }), undefined, `${action}: a regra não decide`);
}
console.log("regra de atualizar o sistema: ok");

// A regra de data e hora num polkit de mentira: node testes/regra-data-e-hora.js
const assert = require("assert");
const fs = require("fs");
const path = require("path");

const rules = [];
const polkit = { Result: { YES: "yes", NO: "no", AUTH_ADMIN: "auth_admin" }, addRule: (rule) => rules.push(rule) };
new Function("polkit", fs.readFileSync(path.join(__dirname, "..", "60-koemaos-timedate.rules"), "utf8"))(polkit);
assert.strictEqual(rules.length, 1);

const decide = (id, { active = true, local = true, groups = ["wheel"] } = {}) =>
    rules[0]({ id }, { active, local, isInGroup: (group) => groups.includes(group) });

for (const id of ["set-time", "set-timezone", "set-local-rtc", "set-ntp"]) {
    const action = `org.freedesktop.timedate1.${id}`;
    assert.strictEqual(decide(action), "yes", `${action}: wheel, ativo e local`);
    assert.strictEqual(decide(action, { groups: ["users"] }), undefined, `${action}: fora do wheel`);
    assert.strictEqual(decide(action, { active: false }), undefined, `${action}: sessão inativa`);
    assert.strictEqual(decide(action, { local: false }), undefined, `${action}: sessão remota`);
}
for (const action of [
    "org.freedesktop.NetworkManager.settings.modify.system",
    "org.freedesktop.packagekit.system-update",
    "org.freedesktop.login1.reboot",
    "org.freedesktop.timedate1", // sem o ponto: não é uma ação de data e hora
    "org.freedesktop.timedate1x.set-time",
]) {
    assert.strictEqual(decide(action), undefined, `${action}: a regra não decide`);
}
console.log("regra de data e hora: ok");

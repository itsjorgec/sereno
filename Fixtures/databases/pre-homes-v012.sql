-- pre-homes-v012.sql: a Sereno database at schema v012 (before ADR 0041's v013_homes), written by a runtime
-- with no homes and dumped with sqlite3 .dump. Invented data only (Fixtures/devices.json ids). See Fixtures/README.md.
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
INSERT INTO grdb_migrations VALUES('v001_engine_tables');
INSERT INTO grdb_migrations VALUES('v002_run_tree');
INSERT INTO grdb_migrations VALUES('v003_credential_metadata');
INSERT INTO grdb_migrations VALUES('v004_user_table_metadata');
INSERT INTO grdb_migrations VALUES('v005_device_log');
INSERT INTO grdb_migrations VALUES('v006_dashboards');
INSERT INTO grdb_migrations VALUES('v007_capability_names');
INSERT INTO grdb_migrations VALUES('v008_device_log_last_change');
INSERT INTO grdb_migrations VALUES('v009_capability_aliases');
INSERT INTO grdb_migrations VALUES('v010_flow_runs_views');
INSERT INTO grdb_migrations VALUES('v011_custom_capability_aliases');
INSERT INTO grdb_migrations VALUES('v012_approvals');
CREATE TABLE flows (
    id TEXT PRIMARY KEY NOT NULL,
    slug TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    description TEXT,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    tags TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(tags))
, return_action TEXT);
INSERT INTO flows VALUES('B6D3BD21-D6D8-41EB-987C-997A773EF2A0','evening_lamp','Evening lamp','',1,1,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z','[]',NULL);
INSERT INTO flows VALUES('98B10B79-8C84-467C-8A72-79E8D5BD4EBA','deck_light','Deck light','',1,1,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z','[]',NULL);
INSERT INTO flows VALUES('34287B10-58A9-4C79-82C4-0E6B67BBE4EF','notify_all','Notify all','',1,1,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z','[]','echo');
INSERT INTO flows VALUES('6FF79214-795D-4834-8F76-D234DE846F0A','porch','Porch','',1,1,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z','[]',NULL);
INSERT INTO flows VALUES('5ACC3C79-C7C4-47C6-895C-6C05136F1463','anywhere','Any motion','',1,1,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z','[]','echo');
INSERT INTO flows VALUES('1E9877C7-9C78-42B2-A8D1-B22D16BF39C8','assistant_draft','Assistant draft','',0,1,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z','[]',NULL);
CREATE TABLE actions (
    id TEXT PRIMARY KEY NOT NULL,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    slug TEXT NOT NULL,
    type TEXT NOT NULL,
    name TEXT NOT NULL,
    config TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(config)),
    position_x REAL NOT NULL DEFAULT 0,
    position_y REAL NOT NULL DEFAULT 0,
    notes TEXT,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    UNIQUE (flow_id, slug)
);
INSERT INTO actions VALUES('C6E2C9FA-38F7-4F9D-A623-67699327EF87','B6D3BD21-D6D8-41EB-987C-997A773EF2A0','at_sunset','schedule','At sunset','{"mode":"sunset"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('4B2A47D5-D68D-47CA-91D5-E1E98A95D1E0','B6D3BD21-D6D8-41EB-987C-997A773EF2A0','lamp_on','device_action','Lamp on','{"capability":"on_off","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291","value":true}',0.0,0.0,'',1);
INSERT INTO actions VALUES('F4525069-E077-4022-8C1C-69E22B973583','98B10B79-8C84-467C-8A72-79E8D5BD4EBA','motion','device_event','Motion','{"capability":"motion","condition":"changed","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B2:00000085-0000-1000-8000-0026BB765291"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('4A8E92B9-74AD-4A4A-A20D-7FDD6DB2C2B3','98B10B79-8C84-467C-8A72-79E8D5BD4EBA','lamp_on','device_action','Lamp on','{"capability":"on_off","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B1:00000043-0000-1000-8000-0026BB765291","value":true}',0.0,0.0,'',1);
INSERT INTO actions VALUES('94E9A177-E8FB-480C-A502-94DBF813AA4F','98B10B79-8C84-467C-8A72-79E8D5BD4EBA','tell','send_to_flow','Tell','{"mode":"wait","payload":{},"target_flow":"notify_all"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('90775001-D7A4-44FF-B85A-96EE7755BB82','34287B10-58A9-4C79-82C4-0E6B67BBE4EF','start','webhook','Start','{"path":"notify-all"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('C1E0DED7-733E-4E92-89FA-1AF4124C0C26','34287B10-58A9-4C79-82C4-0E6B67BBE4EF','echo','transform','Echo','{"template":{"notified":true}}',0.0,0.0,'',1);
INSERT INTO actions VALUES('1B5CAC2C-5C38-493E-8E6E-E9C42ABD9AB7','6FF79214-795D-4834-8F76-D234DE846F0A','start','webhook','Start','{"path":"porch"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('93142578-E86B-4613-A63E-1C93B5130814','6FF79214-795D-4834-8F76-D234DE846F0A','ask','approval','Ask','{"body":"{{ flow.name }}","channel":"mac","on_timeout":"denied","timeout":"1d","title":"Was that you?"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('77395207-52E3-4BAC-B992-D3A65693548D','6FF79214-795D-4834-8F76-D234DE846F0A','yes','transform','Yes','{"template":{"ok":true}}',0.0,0.0,'',1);
INSERT INTO actions VALUES('15AB1A35-3770-4539-829D-B0AE0A02EA29','6FF79214-795D-4834-8F76-D234DE846F0A','no','transform','No','{"template":{"ok":false}}',0.0,0.0,'',1);
INSERT INTO actions VALUES('E4D87E3C-C7FA-477C-804F-7E9E91CD9E46','5ACC3C79-C7C4-47C6-895C-6C05136F1463','start','device_event','Start','{"capability":"motion","condition":"changed","device_id":"any"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('F4F19E0C-7C99-4BE5-A107-B93A5F16D869','5ACC3C79-C7C4-47C6-895C-6C05136F1463','echo','transform','Echo','{"template":{"ok":true}}',0.0,0.0,'',1);
INSERT INTO actions VALUES('EF08B375-A1EF-4598-9C92-2A7032D2E12B','1E9877C7-9C78-42B2-A8D1-B22D16BF39C8','start','webhook','Start','{"path":"draft"}',0.0,0.0,'',1);
INSERT INTO actions VALUES('A991F3E4-B1EF-4D35-88FC-5510D90F2777','1E9877C7-9C78-42B2-A8D1-B22D16BF39C8','lamp_off','device_action','Lamp off','{"capability":"on_off","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291","value":false}',0.0,0.0,'',1);
CREATE TABLE edges (
    id INTEGER PRIMARY KEY,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    from_action_id TEXT NOT NULL REFERENCES actions(id) ON DELETE CASCADE,
    from_port TEXT NOT NULL,
    to_action_id TEXT NOT NULL REFERENCES actions(id) ON DELETE CASCADE
);
INSERT INTO edges VALUES(1,'B6D3BD21-D6D8-41EB-987C-997A773EF2A0','C6E2C9FA-38F7-4F9D-A623-67699327EF87','default','4B2A47D5-D68D-47CA-91D5-E1E98A95D1E0');
INSERT INTO edges VALUES(2,'98B10B79-8C84-467C-8A72-79E8D5BD4EBA','F4525069-E077-4022-8C1C-69E22B973583','default','4A8E92B9-74AD-4A4A-A20D-7FDD6DB2C2B3');
INSERT INTO edges VALUES(3,'98B10B79-8C84-467C-8A72-79E8D5BD4EBA','4A8E92B9-74AD-4A4A-A20D-7FDD6DB2C2B3','default','94E9A177-E8FB-480C-A502-94DBF813AA4F');
INSERT INTO edges VALUES(4,'34287B10-58A9-4C79-82C4-0E6B67BBE4EF','90775001-D7A4-44FF-B85A-96EE7755BB82','default','C1E0DED7-733E-4E92-89FA-1AF4124C0C26');
INSERT INTO edges VALUES(5,'6FF79214-795D-4834-8F76-D234DE846F0A','1B5CAC2C-5C38-493E-8E6E-E9C42ABD9AB7','default','93142578-E86B-4613-A63E-1C93B5130814');
INSERT INTO edges VALUES(6,'6FF79214-795D-4834-8F76-D234DE846F0A','93142578-E86B-4613-A63E-1C93B5130814','approved','77395207-52E3-4BAC-B992-D3A65693548D');
INSERT INTO edges VALUES(7,'6FF79214-795D-4834-8F76-D234DE846F0A','93142578-E86B-4613-A63E-1C93B5130814','denied','15AB1A35-3770-4539-829D-B0AE0A02EA29');
INSERT INTO edges VALUES(8,'5ACC3C79-C7C4-47C6-895C-6C05136F1463','E4D87E3C-C7FA-477C-804F-7E9E91CD9E46','default','F4F19E0C-7C99-4BE5-A107-B93A5F16D869');
INSERT INTO edges VALUES(9,'1E9877C7-9C78-42B2-A8D1-B22D16BF39C8','EF08B375-A1EF-4598-9C92-2A7032D2E12B','default','A991F3E4-B1EF-4D35-88FC-5510D90F2777');
CREATE TABLE flow_versions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    version INTEGER NOT NULL,
    snapshot TEXT NOT NULL CHECK (json_valid(snapshot)),
    saved_at TEXT NOT NULL,
    UNIQUE (flow_id, version)
);
INSERT INTO flow_versions VALUES(1,'B6D3BD21-D6D8-41EB-987C-997A773EF2A0',1,'{"actions":[{"config":{"mode":"sunset"},"enabled":true,"id":"C6E2C9FA-38F7-4F9D-A623-67699327EF87","name":"At sunset","notes":"","position":{"x":0,"y":0},"slug":"at_sunset","type":"schedule"},{"config":{"capability":"on_off","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291","value":true},"enabled":true,"id":"4B2A47D5-D68D-47CA-91D5-E1E98A95D1E0","name":"Lamp on","notes":"","position":{"x":0,"y":0},"slug":"lamp_on","type":"device_action"}],"created_at":"2026-11-18T11:06:40.000Z","description":"","edges":[{"from":"at_sunset","port":"default","to":"lamp_on"}],"enabled":true,"id":"B6D3BD21-D6D8-41EB-987C-997A773EF2A0","name":"Evening lamp","slug":"evening_lamp","tags":[],"updated_at":"2026-11-18T11:06:40.000Z","version":1}','2026-11-18T11:06:40.000Z');
INSERT INTO flow_versions VALUES(2,'98B10B79-8C84-467C-8A72-79E8D5BD4EBA',1,'{"actions":[{"config":{"capability":"motion","condition":"changed","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B2:00000085-0000-1000-8000-0026BB765291"},"enabled":true,"id":"F4525069-E077-4022-8C1C-69E22B973583","name":"Motion","notes":"","position":{"x":0,"y":0},"slug":"motion","type":"device_event"},{"config":{"capability":"on_off","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B1:00000043-0000-1000-8000-0026BB765291","value":true},"enabled":true,"id":"4A8E92B9-74AD-4A4A-A20D-7FDD6DB2C2B3","name":"Lamp on","notes":"","position":{"x":0,"y":0},"slug":"lamp_on","type":"device_action"},{"config":{"mode":"wait","payload":{},"target_flow":"notify_all"},"enabled":true,"id":"94E9A177-E8FB-480C-A502-94DBF813AA4F","name":"Tell","notes":"","position":{"x":0,"y":0},"slug":"tell","type":"send_to_flow"}],"created_at":"2026-11-18T11:06:40.000Z","description":"","edges":[{"from":"motion","port":"default","to":"lamp_on"},{"from":"lamp_on","port":"default","to":"tell"}],"enabled":true,"id":"98B10B79-8C84-467C-8A72-79E8D5BD4EBA","name":"Deck light","slug":"deck_light","tags":[],"updated_at":"2026-11-18T11:06:40.000Z","version":1}','2026-11-18T11:06:40.000Z');
INSERT INTO flow_versions VALUES(3,'34287B10-58A9-4C79-82C4-0E6B67BBE4EF',1,'{"actions":[{"config":{"path":"notify-all"},"enabled":true,"id":"90775001-D7A4-44FF-B85A-96EE7755BB82","name":"Start","notes":"","position":{"x":0,"y":0},"slug":"start","type":"webhook"},{"config":{"template":{"notified":true}},"enabled":true,"id":"C1E0DED7-733E-4E92-89FA-1AF4124C0C26","name":"Echo","notes":"","position":{"x":0,"y":0},"slug":"echo","type":"transform"}],"created_at":"2026-11-18T11:06:40.000Z","description":"","edges":[{"from":"start","port":"default","to":"echo"}],"enabled":true,"id":"34287B10-58A9-4C79-82C4-0E6B67BBE4EF","name":"Notify all","return_action":"echo","slug":"notify_all","tags":[],"updated_at":"2026-11-18T11:06:40.000Z","version":1}','2026-11-18T11:06:40.000Z');
INSERT INTO flow_versions VALUES(4,'6FF79214-795D-4834-8F76-D234DE846F0A',1,'{"actions":[{"config":{"path":"porch"},"enabled":true,"id":"1B5CAC2C-5C38-493E-8E6E-E9C42ABD9AB7","name":"Start","notes":"","position":{"x":0,"y":0},"slug":"start","type":"webhook"},{"config":{"body":"{{ flow.name }}","channel":"mac","on_timeout":"denied","timeout":"1d","title":"Was that you?"},"enabled":true,"id":"93142578-E86B-4613-A63E-1C93B5130814","name":"Ask","notes":"","position":{"x":0,"y":0},"slug":"ask","type":"approval"},{"config":{"template":{"ok":true}},"enabled":true,"id":"77395207-52E3-4BAC-B992-D3A65693548D","name":"Yes","notes":"","position":{"x":0,"y":0},"slug":"yes","type":"transform"},{"config":{"template":{"ok":false}},"enabled":true,"id":"15AB1A35-3770-4539-829D-B0AE0A02EA29","name":"No","notes":"","position":{"x":0,"y":0},"slug":"no","type":"transform"}],"created_at":"2026-11-18T11:06:40.000Z","description":"","edges":[{"from":"start","port":"default","to":"ask"},{"from":"ask","port":"approved","to":"yes"},{"from":"ask","port":"denied","to":"no"}],"enabled":true,"id":"6FF79214-795D-4834-8F76-D234DE846F0A","name":"Porch","slug":"porch","tags":[],"updated_at":"2026-11-18T11:06:40.000Z","version":1}','2026-11-18T11:06:40.000Z');
INSERT INTO flow_versions VALUES(5,'5ACC3C79-C7C4-47C6-895C-6C05136F1463',1,'{"actions":[{"config":{"capability":"motion","condition":"changed","device_id":"any"},"enabled":true,"id":"E4D87E3C-C7FA-477C-804F-7E9E91CD9E46","name":"Start","notes":"","position":{"x":0,"y":0},"slug":"start","type":"device_event"},{"config":{"template":{"ok":true}},"enabled":true,"id":"F4F19E0C-7C99-4BE5-A107-B93A5F16D869","name":"Echo","notes":"","position":{"x":0,"y":0},"slug":"echo","type":"transform"}],"created_at":"2026-11-18T11:06:40.000Z","description":"","edges":[{"from":"start","port":"default","to":"echo"}],"enabled":true,"id":"5ACC3C79-C7C4-47C6-895C-6C05136F1463","name":"Any motion","return_action":"echo","slug":"anywhere","tags":[],"updated_at":"2026-11-18T11:06:40.000Z","version":1}','2026-11-18T11:06:40.000Z');
INSERT INTO flow_versions VALUES(6,'1E9877C7-9C78-42B2-A8D1-B22D16BF39C8',1,'{"actions":[{"config":{"path":"draft"},"enabled":true,"id":"EF08B375-A1EF-4598-9C92-2A7032D2E12B","name":"Start","notes":"","position":{"x":0,"y":0},"slug":"start","type":"webhook"},{"config":{"capability":"on_off","device_id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291","value":false},"enabled":true,"id":"A991F3E4-B1EF-4D35-88FC-5510D90F2777","name":"Lamp off","notes":"","position":{"x":0,"y":0},"slug":"lamp_off","type":"device_action"}],"created_at":"2026-11-18T11:06:40.000Z","description":"","edges":[{"from":"start","port":"default","to":"lamp_off"}],"enabled":false,"id":"1E9877C7-9C78-42B2-A8D1-B22D16BF39C8","name":"Assistant draft","slug":"assistant_draft","tags":[],"updated_at":"2026-11-18T11:06:40.000Z","version":1}','2026-11-18T11:06:40.000Z');
CREATE TABLE runs (
    id TEXT PRIMARY KEY NOT NULL,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    flow_version INTEGER NOT NULL,
    trigger_action_id TEXT,
    status TEXT NOT NULL,
    started_at TEXT NOT NULL,
    finished_at TEXT,
    error TEXT CHECK (json_valid(error))
, parent_run_id TEXT, depth INTEGER NOT NULL DEFAULT 0);
INSERT INTO runs VALUES('DBDBFB1A-29BB-4023-B13A-C3FF93C153E4','B6D3BD21-D6D8-41EB-987C-997A773EF2A0',1,'C6E2C9FA-38F7-4F9D-A623-67699327EF87','succeeded','2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z',NULL,NULL,0);
INSERT INTO runs VALUES('195CA62C-A23A-4115-8E64-1804F8B377D6','6FF79214-795D-4834-8F76-D234DE846F0A',1,'1B5CAC2C-5C38-493E-8E6E-E9C42ABD9AB7','waiting','2026-11-18T11:06:40.000Z',NULL,NULL,NULL,0);
CREATE TABLE action_executions (
    id TEXT PRIMARY KEY NOT NULL,
    run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
    action_id TEXT NOT NULL,
    status TEXT NOT NULL,
    input TEXT CHECK (json_valid(input)),
    output TEXT CHECK (json_valid(output)),
    error TEXT CHECK (json_valid(error)),
    started_at TEXT NOT NULL,
    finished_at TEXT,
    attempt INTEGER NOT NULL DEFAULT 1
, parent_execution_id TEXT, port TEXT, action_slug TEXT, action_type TEXT);
INSERT INTO action_executions VALUES('5FBB8CB5-8BE5-402F-8FC5-9725B8A752D1','DBDBFB1A-29BB-4023-B13A-C3FF93C153E4','C6E2C9FA-38F7-4F9D-A623-67699327EF87','succeeded','{"fired_at":"string","mode":"string","scheduled_for":"string","synthetic":true}','{"fired_at":"string","mode":"string","scheduled_for":"string","synthetic":true}',NULL,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z',1,NULL,NULL,'at_sunset','schedule');
INSERT INTO action_executions VALUES('4E00D52E-A84F-4601-9A7D-28ACC3241F84','DBDBFB1A-29BB-4023-B13A-C3FF93C153E4','4B2A47D5-D68D-47CA-91D5-E1E98A95D1E0','succeeded','{"fired_at":"string","mode":"string","scheduled_for":"string","synthetic":true}','{"capability":"on_off","confirmed_by":"notification","confirmed_value":true,"device":{"home":null,"id":"homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291","name":"Living Room Lamp","room":"Living Room","type":"light"},"latency_ms":0,"requested_value":true,"verified":true}',NULL,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z',1,'5FBB8CB5-8BE5-402F-8FC5-9725B8A752D1','default','lamp_on','device_action');
INSERT INTO action_executions VALUES('5C1223BE-C60B-435F-BA99-76BC32636774','195CA62C-A23A-4115-8E64-1804F8B377D6','1B5CAC2C-5C38-493E-8E6E-E9C42ABD9AB7','succeeded','{"body":null,"headers":null,"method":"string","path":"string","query":null,"received_at":"string","synthetic":true}','{"body":null,"headers":null,"method":"string","path":"string","query":null,"received_at":"string","synthetic":true}',NULL,'2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z',1,NULL,NULL,'start','webhook');
INSERT INTO action_executions VALUES('036A9BC3-49F8-46E3-935C-200A2A46CFAD','195CA62C-A23A-4115-8E64-1804F8B377D6','93142578-E86B-4613-A63E-1C93B5130814','waiting','{"body":null,"headers":null,"method":"string","path":"string","query":null,"received_at":"string","synthetic":true}',NULL,NULL,'2026-11-18T11:06:40.000Z',NULL,1,'5C1223BE-C60B-435F-BA99-76BC32636774','default','ask','approval');
CREATE TABLE devices_cache (
    id TEXT PRIMARY KEY NOT NULL,
    backend TEXT NOT NULL,
    name TEXT NOT NULL,
    room TEXT,
    type TEXT NOT NULL,
    capabilities TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(capabilities)),
    last_seen TEXT,
    reachable INTEGER NOT NULL DEFAULT 0 CHECK (reachable IN (0, 1))
, removed_at TEXT, capability_names TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(capability_names)));
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000001:00000085-0000-1000-8000-0026BB765291','homekit','Living Room Motion','Living Room','sensor','["motion","battery"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291','homekit','Living Room Lamp','Living Room','light','["on_off","brightness","color_temperature"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000003:0000008A-0000-1000-8000-0026BB765291','homekit','Living Room Climate','Living Room','sensor','["temperature","humidity","battery"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000004:00000047-0000-1000-8000-0026BB765291','homekit','TV Plug','Living Room','outlet','["on_off","power_state","custom(E863F10D-079E-48FF-8F27-9C2605A29F52)","custom(E863F10C-079E-48FF-8F27-9C2605A29F52)"]','2026-09-19T00:42:08.000Z',1,NULL,'{"custom(E863F10C-079E-48FF-8F27-9C2605A29F52)":"Total Consumption"}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000005:00000045-0000-1000-8000-0026BB765291','homekit','Front Door','Entry','lock','["lock","battery"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000006:00000080-0000-1000-8000-0026BB765291','homekit','Front Door Contact','Entry','sensor','["contact","battery"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000007:00000085-0000-1000-8000-0026BB765291','homekit','Hallway Motion','Hallway','sensor','["motion","light_level","battery"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000008:00000043-0000-1000-8000-0026BB765291','homekit','Kitchen Lights','Kitchen','light','["on_off","brightness"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000009:00000083-0000-1000-8000-0026BB765291','homekit','Under-Sink Leak','Kitchen','sensor','["leak","battery"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000010:00000043-0000-1000-8000-0026BB765291','homekit','Bedroom Lamp','Bedroom','light','["on_off","brightness","color_hsb"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000011:0000008D-0000-1000-8000-0026BB765291','homekit','Office Air Monitor','Office','sensor','["air_quality","co2","temperature","humidity"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000012:00000041-0000-1000-8000-0026BB765291','homekit','Garage Door','Garage','garage_door','["target_position","current_position","contact"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000013:000000BD-0000-1000-8000-0026BB765291','homekit','Nursery Humidifier','Nursery','humidifier','["on_off","humidity","humidifier_threshold"]','2026-09-16T08:12:44.000Z',0,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000014:00000086-0000-1000-8000-0026BB765291','homekit','Office Occupancy','Office','sensor','["occupancy"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000015:000000B7-0000-1000-8000-0026BB765291','homekit','Bedroom Fan','Bedroom','fan','["on_off","fan_speed","fan_direction","oscillate"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000016:0000004A-0000-1000-8000-0026BB765291','homekit','Hallway Thermostat','Hallway','thermostat','["temperature","target_temperature","thermostat_mode","thermostat_state","target_humidity"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000017:0000008C-0000-1000-8000-0026BB765291','homekit','Study Blind','Study','window_covering','["position","percent_open","position_state","obstruction_detected"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000018:0000007E-0000-1000-8000-0026BB765291','homekit','Home Security','Entry','security_system','["security_system"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000019:0000007F-0000-1000-8000-0026BB765291','homekit','Kitchen CO Sensor','Kitchen','sensor','["carbon_monoxide","carbon_monoxide_level","low_battery"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B1:00000043-0000-1000-8000-0026BB765291','homekit','Living Room Lamp','Living Room','light','["on_off","brightness"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
INSERT INTO devices_cache VALUES('homekit:6C1E2A7B-4F3D-4C8A-9E21-0000000000B2:00000085-0000-1000-8000-0026BB765291','homekit','Deck Motion','Deck','sensor','["motion"]','2026-09-19T00:42:08.000Z',1,NULL,'{}');
CREATE TABLE device_state_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id TEXT NOT NULL,
    capability TEXT NOT NULL,
    value TEXT NOT NULL CHECK (json_valid(value)),
    observed_at TEXT NOT NULL
, previous TEXT CHECK (previous IS NULL OR json_valid(previous)), kind TEXT NOT NULL DEFAULT 'state' CHECK (kind IN ('state', 'reachability', 'added', 'removed')));
INSERT INTO device_state_log VALUES(1,'homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291','on_off','true','2026-12-01T05:52:54.966Z','true','state');
CREATE TABLE credentials (
    name TEXT PRIMARY KEY NOT NULL,
    keychain_ref BLOB
, kind TEXT NOT NULL DEFAULT 'custom', created_at TEXT, last_used_at TEXT, note TEXT);
CREATE TABLE settings (
    key TEXT PRIMARY KEY NOT NULL,
    value TEXT CHECK (json_valid(value))
);
INSERT INTO settings VALUES('location.latitude','41.9');
INSERT INTO settings VALUES('location.longitude','-87.6');
CREATE TABLE meta_user_tables (
    "table" TEXT PRIMARY KEY,
    created_at TEXT NOT NULL
, retention_days INTEGER);
CREATE TABLE meta_user_table_columns (
    "table" TEXT NOT NULL,
    name TEXT NOT NULL,
    type TEXT NOT NULL,
    created_at TEXT NOT NULL,
    PRIMARY KEY ("table", name)
);
CREATE TABLE dashboards (
    id TEXT PRIMARY KEY,
    slug TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    description TEXT,
    definition TEXT NOT NULL CHECK (json_valid(definition)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
INSERT INTO dashboards VALUES('1AF6C15D-3F1C-43E0-A53E-A2A4C9B49D96','climate','Climate',NULL,'{"grid":{"columns":12},"panels":[]}','2026-11-18T11:06:40.000Z','2026-11-18T11:06:40.000Z');
CREATE TABLE capability_aliases (
    characteristic TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    unit TEXT,
    kind TEXT NOT NULL CHECK (kind IN ('toggle', 'number', 'text', 'list')),
    number_min REAL,
    number_max REAL,
    number_step REAL,
    list_values TEXT CHECK (list_values IS NULL OR json_valid(list_values)),
    treat_as TEXT,
    writable INTEGER NOT NULL DEFAULT 0 CHECK (writable IN (0, 1)),
    hidden INTEGER NOT NULL DEFAULT 0 CHECK (hidden IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE TABLE approval_channels (
    id TEXT PRIMARY KEY NOT NULL,
    slug TEXT NOT NULL UNIQUE,
    kind TEXT NOT NULL CHECK (kind IN ('mac', 'slack', 'discord', 'teams')),
    name TEXT NOT NULL,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    config TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(config) AND json_type(config) = 'object'),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
INSERT INTO approval_channels VALUES('5E2E0A00-0000-4000-8000-000000000001','mac','mac','This Mac',1,'{}','2026-12-01T05:52:54.932Z','2026-12-01T05:52:54.932Z');
CREATE TABLE pending_approvals (
    id TEXT PRIMARY KEY NOT NULL,
    run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
    execution_id TEXT NOT NULL,
    flow_id TEXT NOT NULL,
    flow_version INTEGER NOT NULL,
    channel_id TEXT NOT NULL,
    token_hash BLOB NOT NULL UNIQUE CHECK (typeof(token_hash) = 'blob' AND length(token_hash) = 32),
    requested_at TEXT NOT NULL,
    expires_at TEXT NOT NULL,
    on_timeout TEXT NOT NULL CHECK (on_timeout IN ('denied', 'approved')),
    responders TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(responders) AND json_type(responders) = 'array'),
    rendered_title TEXT,
    rendered_body TEXT,
    labels TEXT NOT NULL CHECK (json_valid(labels)),
    message_ref TEXT CHECK (message_ref IS NULL OR json_valid(message_ref)),
    state TEXT NOT NULL DEFAULT 'pending'
        CHECK (state IN ('pending', 'answered', 'timed_out', 'cancelled')),
    decision TEXT CHECK (decision IS NULL OR decision IN ('approved', 'denied', 'timed_out')),
    decided_by TEXT CHECK (decided_by IS NULL OR json_valid(decided_by)),
    decided_at TEXT,
    comment TEXT,
    refused_responders INTEGER NOT NULL DEFAULT 0
);
INSERT INTO pending_approvals VALUES('18C4187A-9047-486F-8D9C-73D32FE2D461','195CA62C-A23A-4115-8E64-1804F8B377D6','036A9BC3-49F8-46E3-935C-200A2A46CFAD','6FF79214-795D-4834-8F76-D234DE846F0A',1,'5E2E0A00-0000-4000-8000-000000000001',x'ea0f8ed394d43461c0c67c1cf6fda6ff8a868ae15bf04f8919f581242bb4b08f','2026-11-18T11:06:40.000Z','2026-11-19T11:06:40.000Z','denied','[]','Was that you?','Porch','{"approve":"Approve","deny":"Deny"}','{"recording":1}','pending',NULL,NULL,NULL,NULL,0);
CREATE VIEW builtin_device_events AS
SELECT l.id, l.observed_at, l.device_id, c.name AS device_name, c.room, l.capability, l.value,
    l.previous, l.kind
FROM device_state_log l LEFT JOIN devices_cache c ON c.id = l.device_id;
CREATE VIEW builtin_flow_runs AS
SELECT r.id, r.flow_id, f.slug AS flow_slug, f.name AS flow_name, f.enabled AS flow_enabled,
    t.slug AS trigger_slug, t.name AS trigger_name, t.type AS trigger_type,
    r.status, r.started_at, r.finished_at,
    CASE WHEN r.finished_at IS NULL THEN NULL
        ELSE CAST(round((julianday(r.finished_at) - julianday(r.started_at)) * 86400000) AS INTEGER)
    END AS duration_ms,
    json_extract(r.error, '$.code') AS error_code,
    json_extract(r.error, '$.message') AS error_message,
    json_extract(r.error, '$.action') AS error_action,
    (SELECT count(*) FROM action_executions e WHERE e.run_id = r.id) AS steps,
    (SELECT coalesce(sum(e.attempt - 1), 0) FROM action_executions e WHERE e.run_id = r.id) AS retries,
    (SELECT coalesce(e.action_slug, a.slug) FROM action_executions e
        LEFT JOIN actions a ON a.id = e.action_id
        WHERE e.run_id = r.id AND e.status = 'failed' ORDER BY e.started_at, e.id LIMIT 1) AS failed_step
FROM runs r
    LEFT JOIN flows f ON f.id = r.flow_id
    LEFT JOIN actions t ON t.id = r.trigger_action_id;
CREATE VIEW builtin_flows AS
SELECT f.id, f.slug, f.name, f.enabled, f.version, f.created_at, f.updated_at,
    (SELECT CASE WHEN count(DISTINCT a.type) > 1 THEN 'mixed' ELSE min(a.type) END FROM actions a
        WHERE a.flow_id = f.id AND a.type IN ('device_event', 'schedule', 'webhook')) AS trigger_type,
    (SELECT r.started_at FROM runs r WHERE r.flow_id = f.id
        ORDER BY r.started_at DESC, r.id DESC LIMIT 1) AS last_run_at,
    (SELECT r.status FROM runs r WHERE r.flow_id = f.id
        ORDER BY r.started_at DESC, r.id DESC LIMIT 1) AS last_run_status,
    (SELECT count(*) FROM runs r WHERE r.flow_id = f.id
        AND r.started_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day')) AS runs_24h,
    (SELECT count(*) FROM runs r WHERE r.flow_id = f.id AND r.status = 'failed'
        AND r.started_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day')) AS failures_24h
FROM flows f;
CREATE INDEX idx_edges_flow_id ON edges(flow_id);
CREATE INDEX idx_edges_from_action_id ON edges(from_action_id);
CREATE INDEX idx_edges_to_action_id ON edges(to_action_id);
CREATE INDEX idx_runs_flow_id_started_at ON runs(flow_id, started_at);
CREATE INDEX idx_device_state_log_device_id_observed_at ON device_state_log(device_id, observed_at);
CREATE INDEX idx_runs_status_started_at ON runs(status, started_at);
CREATE INDEX idx_runs_started_at ON runs(started_at);
CREATE INDEX idx_action_executions_run_id_started_at ON action_executions(run_id, started_at);
CREATE INDEX idx_device_state_log_observed_at ON device_state_log(observed_at);
CREATE INDEX idx_device_state_log_device_kind_capability_observed_at ON device_state_log(device_id, kind, capability, observed_at);
CREATE INDEX idx_pending_approvals_run_id ON pending_approvals(run_id);
CREATE INDEX idx_pending_approvals_flow_id_state ON pending_approvals(flow_id, state);
CREATE INDEX idx_pending_approvals_state_expires_at ON pending_approvals(state, expires_at);
CREATE INDEX idx_pending_approvals_requested_at ON pending_approvals(requested_at);
COMMIT;

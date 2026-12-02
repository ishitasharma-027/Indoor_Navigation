-- ====================================================================
-- Indoor Navigation & SLAM System: Supabase Seed Data
-- File: supabase/seed.sql
-- ====================================================================

-- Insert Default Building
INSERT INTO public.buildings (
    id, name, code, description, scale_pixels_per_meter, published_version, published_at
) VALUES (
    'eng_block',
    'Engineering & Technology Block',
    'ETB-01',
    'Main college building with research labs, classrooms, library, and faculty offices.',
    10.0,
    1,
    NOW()
) ON CONFLICT (id) DO UPDATE SET
    name = EXCLUDED.name,
    code = EXCLUDED.code,
    published_version = EXCLUDED.published_version;

-- Insert Ground Floor
INSERT INTO public.floors (
    id, building_id, name, short_name, level, width, height, is_draft
) VALUES (
    'floor_g',
    'eng_block',
    'Ground Floor',
    'Level 0',
    0,
    700.0,
    500.0,
    false
) ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name;

-- Insert First Floor
INSERT INTO public.floors (
    id, building_id, name, short_name, level, width, height, is_draft
) VALUES (
    'floor_1',
    'eng_block',
    'First Floor',
    'Level 1',
    1,
    700.0,
    500.0,
    false
) ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name;

-- Insert Ground Floor Destinations
INSERT INTO public.destinations (
    id, building_id, floor_id, name, category, node_id, x, y, description, is_draft
) VALUES
('dest_g_entrance', 'eng_block', 'floor_g', 'Main Entrance', 'entrance', 'node_g_entrance', 350.0, 430.0, 'Primary building entrance from campus plaza', false),
('dest_g_reception', 'eng_block', 'floor_g', 'Reception Desk', 'office', 'node_g_corr_south', 350.0, 320.0, 'Visitor check-in and information desk', false),
('dest_g_comp_lab', 'eng_block', 'floor_g', 'Computer Lab', 'laboratory', 'node_g_door_lab1', 250.0, 180.0, 'High-performance computing lab', false),
('dest_g_robotics_lab', 'eng_block', 'floor_g', 'Robotics & SLAM Lab', 'laboratory', 'node_g_door_lab2', 450.0, 180.0, 'Robotics and Computer Vision Research Lab', false),
('dest_g_auditorium', 'eng_block', 'floor_g', 'Main Auditorium', 'auditorium', 'node_g_door_aud', 450.0, 340.0, 'Grand hall for lectures and seminars', false),
('dest_g_stairs', 'eng_block', 'floor_g', 'Ground Floor Stairs', 'staircase', 'node_g_stairs', 300.0, 200.0, 'Stairwell connecting to Floor 1', false),
('dest_g_lift', 'eng_block', 'floor_g', 'Ground Floor Lift', 'lift', 'node_g_lift', 400.0, 200.0, 'Passenger elevator to all floors', false)
ON CONFLICT (id) DO NOTHING;

-- Insert First Floor Destinations
INSERT INTO public.destinations (
    id, building_id, floor_id, name, category, node_id, x, y, description, is_draft
) VALUES
('dest_f1_library', 'eng_block', 'floor_1', 'Central Library', 'library', 'node_f1_door_lib', 250.0, 180.0, 'Digital library and study area', false),
('dest_f1_ai_lab', 'eng_block', 'floor_1', 'AI & Vision Lab', 'laboratory', 'node_f1_door_ai', 450.0, 180.0, 'Advanced AI Research and Vision Lab', false),
('dest_f1_classroom_101', 'eng_block', 'floor_1', 'Lecture Hall 101', 'classroom', 'node_f1_door_cr1', 250.0, 340.0, 'Smart classroom with projector', false),
('dest_f1_hod_office', 'eng_block', 'floor_1', 'HOD Office', 'office', 'node_f1_door_hod', 450.0, 340.0, 'Head of Department office suite', false),
('dest_f1_stairs', 'eng_block', 'floor_1', 'First Floor Stairs', 'staircase', 'node_f1_stairs', 300.0, 200.0, 'Stairwell connecting to Ground Floor', false),
('dest_f1_lift', 'eng_block', 'floor_1', 'First Floor Lift', 'lift', 'node_f1_lift', 400.0, 200.0, 'Passenger elevator to all floors', false)
ON CONFLICT (id) DO NOTHING;

-- Insert Visual Landmarks (Ground & First floor)
INSERT INTO public.landmarks (
    id, building_id, floor_id, name, category, x, y, facing_angle_deg, keypoint_count, is_draft
) VALUES
('lm_g_entrance_sign', 'eng_block', 'floor_g', 'Entrance Directory Sign', 'signboard', 350.0, 400.0, 0.0, 120, false),
('lm_g_reception_desk', 'eng_block', 'floor_g', 'Reception Desk Logo', 'general', 350.0, 310.0, 180.0, 85, false),
('lm_g_stairs_sign', 'eng_block', 'floor_g', 'Ground Floor Stair Sign', 'staircase', 300.0, 210.0, 90.0, 95, false),
('lm_g_lift_lobby', 'eng_block', 'floor_g', 'Elevator Call Panel', 'lift', 400.0, 210.0, 270.0, 110, false),
('lm_g_robotics_door', 'eng_block', 'floor_g', 'Robotics Lab Door Plate', 'door', 445.0, 180.0, 270.0, 90, false),
('lm_f1_library_banner', 'eng_block', 'floor_1', 'Library Welcome Sign', 'signboard', 255.0, 180.0, 90.0, 105, false),
('lm_f1_stairs_sign', 'eng_block', 'floor_1', 'Level 1 Stair Sign', 'staircase', 300.0, 210.0, 90.0, 95, false),
('lm_f1_lift_lobby', 'eng_block', 'floor_1', 'Level 1 Elevator Panel', 'lift', 400.0, 210.0, 270.0, 100, false)
ON CONFLICT (id) DO NOTHING;

-- Insert Ground Floor Corridor Nodes
INSERT INTO public.nav_nodes (id, building_id, floor_id, name, type, x, y, is_draft) VALUES
('node_g_entrance', 'eng_block', 'floor_g', 'Main Entrance', 'entrance', 350.0, 430.0, false),
('node_g_lobby', 'eng_block', 'floor_g', 'Main Lobby', 'corridor', 350.0, 380.0, false),
('node_g_corr_south', 'eng_block', 'floor_g', 'South Corridor', 'corridor', 350.0, 270.0, false),
('node_g_corr_center', 'eng_block', 'floor_g', 'Central Hallway', 'corridor', 350.0, 200.0, false),
('node_g_door_lab1', 'eng_block', 'floor_g', 'Computer Lab Door', 'door', 250.0, 180.0, false),
('node_g_door_lab2', 'eng_block', 'floor_g', 'Robotics Lab Door', 'door', 450.0, 180.0, false),
('node_g_door_faculty', 'eng_block', 'floor_g', 'Faculty Room Door', 'door', 250.0, 340.0, false),
('node_g_door_aud', 'eng_block', 'floor_g', 'Auditorium Door', 'door', 450.0, 340.0, false),
('node_g_stairs', 'eng_block', 'floor_g', 'Staircase Access', 'staircase', 300.0, 200.0, false),
('node_g_lift', 'eng_block', 'floor_g', 'Lift Access', 'lift', 400.0, 200.0, false)
ON CONFLICT (id) DO NOTHING;

-- Insert First Floor Corridor Nodes
INSERT INTO public.nav_nodes (id, building_id, floor_id, name, type, x, y, is_draft) VALUES
('node_f1_corr_center', 'eng_block', 'floor_1', 'Level 1 Central Hall', 'corridor', 350.0, 200.0, false),
('node_f1_corr_south', 'eng_block', 'floor_1', 'Level 1 South Hall', 'corridor', 350.0, 270.0, false),
('node_f1_door_lib', 'eng_block', 'floor_1', 'Library Door', 'door', 250.0, 180.0, false),
('node_f1_door_ai', 'eng_block', 'floor_1', 'AI Lab Door', 'door', 450.0, 180.0, false),
('node_f1_door_cr1', 'eng_block', 'floor_1', 'Classroom 101 Door', 'door', 250.0, 340.0, false),
('node_f1_door_hod', 'eng_block', 'floor_1', 'HOD Office Door', 'door', 450.0, 340.0, false),
('node_f1_stairs', 'eng_block', 'floor_1', 'Level 1 Stair Access', 'staircase', 300.0, 200.0, false),
('node_f1_lift', 'eng_block', 'floor_1', 'Level 1 Lift Access', 'lift', 400.0, 200.0, false)
ON CONFLICT (id) DO NOTHING;

-- Insert Inter-floor Connections
INSERT INTO public.inter_floor_connections (
    id, building_id, name, type, from_floor_id, to_floor_id, from_node_id, to_node_id, bidirectional, travel_cost, instruction, is_draft
) VALUES
('conn_stairs_g_f1', 'eng_block', 'Central Stairwell', 'staircase', 'floor_g', 'floor_1', 'node_g_stairs', 'node_f1_stairs', true, 12.0, 'Take the central staircase to Floor 1', false),
('conn_lift_g_f1', 'eng_block', 'Passenger Elevator', 'lift', 'floor_g', 'floor_1', 'node_g_lift', 'node_f1_lift', true, 8.0, 'Take the elevator to Floor 1', false)
ON CONFLICT (id) DO NOTHING;

-- Insert Published Map Version 1 Initial Snapshot
INSERT INTO public.published_map_versions (
    building_id, version, snapshot_json, change_summary, published_at
) VALUES (
    'eng_block',
    1,
    '{"version": 1, "publishedAt": "2026-10-27T00:00:00Z", "buildingId": "eng_block", "name": "Engineering & Technology Block"}'::jsonb,
    'Initial published building map version',
    NOW()
) ON CONFLICT DO NOTHING;

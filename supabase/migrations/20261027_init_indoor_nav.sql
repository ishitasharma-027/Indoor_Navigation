-- ====================================================================
-- Indoor Navigation & SLAM System: Supabase Relational Schema & Security
-- Migration: 20261027_init_indoor_nav.sql
-- ====================================================================

-- Enable UUID extension if not already available
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- 1. Admin Profiles table for role-based authorization
CREATE TABLE IF NOT EXISTS public.admin_profiles (
    user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    email TEXT,
    role TEXT NOT NULL DEFAULT 'admin',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Function to check if the current requester is an authorized admin
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN AS $$
BEGIN
    RETURN (
        EXISTS (
            SELECT 1 FROM public.admin_profiles
            WHERE user_id = auth.uid() AND role = 'admin'
        )
        OR (
            (auth.jwt() -> 'user_metadata' ->> 'role') = 'admin'
        )
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 2. Buildings Table
CREATE TABLE IF NOT EXISTS public.buildings (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    code TEXT NOT NULL,
    description TEXT DEFAULT '',
    scale_pixels_per_meter DOUBLE PRECISION DEFAULT 10.0,
    published_version INT NOT NULL DEFAULT 1,
    published_at TIMESTAMPTZ DEFAULT NOW(),
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 3. Floors Table
CREATE TABLE IF NOT EXISTS public.floors (
    id TEXT PRIMARY KEY,
    building_id TEXT NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    short_name TEXT NOT NULL,
    level INT NOT NULL DEFAULT 0,
    width DOUBLE PRECISION NOT NULL DEFAULT 700.0,
    height DOUBLE PRECISION NOT NULL DEFAULT 500.0,
    map_image_url TEXT,
    map_image_storage_path TEXT,
    rooms_json JSONB DEFAULT '[]'::jsonb,
    walls_json JSONB DEFAULT '[]'::jsonb,
    is_draft BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 4. Visual Landmarks Table (with OpenCV ORB features)
CREATE TABLE IF NOT EXISTS public.landmarks (
    id TEXT PRIMARY KEY,
    building_id TEXT NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
    floor_id TEXT NOT NULL REFERENCES public.floors(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'general',
    x DOUBLE PRECISION NOT NULL,
    y DOUBLE PRECISION NOT NULL,
    facing_angle_deg DOUBLE PRECISION DEFAULT 0.0,
    image_url TEXT,
    image_storage_path TEXT,
    descriptor_base64 TEXT,
    descriptor_rows INT DEFAULT 0,
    descriptor_cols INT DEFAULT 32,
    keypoint_count INT DEFAULT 0,
    keypoints_json JSONB DEFAULT '[]'::jsonb,
    associated_node_id TEXT,
    is_draft BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 5. Destinations / Points of Interest
CREATE TABLE IF NOT EXISTS public.destinations (
    id TEXT PRIMARY KEY,
    building_id TEXT NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
    floor_id TEXT NOT NULL REFERENCES public.floors(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    category TEXT NOT NULL DEFAULT 'general',
    node_id TEXT NOT NULL,
    x DOUBLE PRECISION NOT NULL,
    y DOUBLE PRECISION NOT NULL,
    description TEXT DEFAULT '',
    is_draft BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 6. Navigation Nodes (Walkable Corridor Graph Waypoints)
CREATE TABLE IF NOT EXISTS public.nav_nodes (
    id TEXT PRIMARY KEY,
    building_id TEXT NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
    floor_id TEXT NOT NULL REFERENCES public.floors(id) ON DELETE CASCADE,
    name TEXT DEFAULT '',
    type TEXT DEFAULT 'corridor',
    x DOUBLE PRECISION NOT NULL,
    y DOUBLE PRECISION NOT NULL,
    is_draft BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 7. Navigation Edges (Walkable Corridor Graph Segments)
CREATE TABLE IF NOT EXISTS public.nav_edges (
    id TEXT PRIMARY KEY,
    floor_id TEXT NOT NULL REFERENCES public.floors(id) ON DELETE CASCADE,
    from_node_id TEXT NOT NULL,
    to_node_id TEXT NOT NULL,
    walkable BOOLEAN DEFAULT true,
    is_draft BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 8. Inter-floor Connections (Staircases and Elevators)
CREATE TABLE IF NOT EXISTS public.inter_floor_connections (
    id TEXT PRIMARY KEY,
    building_id TEXT NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    type TEXT NOT NULL DEFAULT 'staircase',
    from_floor_id TEXT NOT NULL,
    to_floor_id TEXT NOT NULL,
    from_node_id TEXT NOT NULL,
    to_node_id TEXT NOT NULL,
    bidirectional BOOLEAN DEFAULT true,
    travel_cost DOUBLE PRECISION DEFAULT 10.0,
    instruction TEXT DEFAULT 'Transition floors',
    is_draft BOOLEAN DEFAULT false,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 9. Published Map Versions (Atomic Snapshot for Visitor App Synchronization)
CREATE TABLE IF NOT EXISTS public.published_map_versions (
    id BIGSERIAL PRIMARY KEY,
    building_id TEXT NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
    version INT NOT NULL,
    snapshot_json JSONB NOT NULL,
    change_summary TEXT DEFAULT 'Published floor map updates',
    published_by UUID REFERENCES auth.users(id),
    published_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for high performance
CREATE INDEX IF NOT EXISTS idx_floors_bld ON public.floors(building_id);
CREATE INDEX IF NOT EXISTS idx_landmarks_floor ON public.landmarks(floor_id);
CREATE INDEX IF NOT EXISTS idx_destinations_floor ON public.destinations(floor_id);
CREATE INDEX IF NOT EXISTS idx_nav_nodes_floor ON public.nav_nodes(floor_id);
CREATE INDEX IF NOT EXISTS idx_published_versions_bld ON public.published_map_versions(building_id, version DESC);

-- Enable Realtime publication for published_map_versions and buildings
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables 
        WHERE pubname = 'supabase_realtime' AND tablename = 'published_map_versions'
    ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.published_map_versions;
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables 
        WHERE pubname = 'supabase_realtime' AND tablename = 'buildings'
    ) THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE public.buildings;
    END IF;
END $$;

-- ====================================================================
-- ROW LEVEL SECURITY (RLS) POLICIES
-- ====================================================================

ALTER TABLE public.admin_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buildings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.floors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.landmarks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.destinations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.nav_nodes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.nav_edges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inter_floor_connections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.published_map_versions ENABLE ROW LEVEL SECURITY;

-- 1. admin_profiles policies:
CREATE POLICY "Admins can view their own profile"
    ON public.admin_profiles FOR SELECT
    USING (auth.uid() = user_id OR public.is_admin());

-- 2. buildings policies:
-- Public visitors can read buildings
CREATE POLICY "Public can view published buildings"
    ON public.buildings FOR SELECT
    USING (true);

-- Only admins can modify buildings
CREATE POLICY "Admins can insert buildings"
    ON public.buildings FOR INSERT
    WITH CHECK (public.is_admin());

CREATE POLICY "Admins can update buildings"
    ON public.buildings FOR UPDATE
    USING (public.is_admin());

CREATE POLICY "Admins can delete buildings"
    ON public.buildings FOR DELETE
    USING (public.is_admin());

-- 3. published_map_versions policies:
-- Anyone (visitors/anons) can read published versions
CREATE POLICY "Public can view published map versions"
    ON public.published_map_versions FOR SELECT
    USING (true);

-- Only admins can insert published map versions
CREATE POLICY "Admins can publish map versions"
    ON public.published_map_versions FOR INSERT
    WITH CHECK (public.is_admin());

-- 4. floors, destinations, landmarks, nodes, edges policies:
-- Public can view non-draft items
CREATE POLICY "Public can view non-draft floors"
    ON public.floors FOR SELECT
    USING (is_draft = false OR public.is_admin());

CREATE POLICY "Admins can manage floors"
    ON public.floors FOR ALL
    USING (public.is_admin());

CREATE POLICY "Public can view non-draft landmarks"
    ON public.landmarks FOR SELECT
    USING (is_draft = false OR public.is_admin());

CREATE POLICY "Admins can manage landmarks"
    ON public.landmarks FOR ALL
    USING (public.is_admin());

CREATE POLICY "Public can view non-draft destinations"
    ON public.destinations FOR SELECT
    USING (is_draft = false OR public.is_admin());

CREATE POLICY "Admins can manage destinations"
    ON public.destinations FOR ALL
    USING (public.is_admin());

CREATE POLICY "Public can view non-draft nodes"
    ON public.nav_nodes FOR SELECT
    USING (is_draft = false OR public.is_admin());

CREATE POLICY "Admins can manage nodes"
    ON public.nav_nodes FOR ALL
    USING (public.is_admin());

CREATE POLICY "Public can view non-draft edges"
    ON public.nav_edges FOR SELECT
    USING (is_draft = false OR public.is_admin());

CREATE POLICY "Admins can manage edges"
    ON public.nav_edges FOR ALL
    USING (public.is_admin());

CREATE POLICY "Public can view non-draft inter-floor connections"
    ON public.inter_floor_connections FOR SELECT
    USING (is_draft = false OR public.is_admin());

CREATE POLICY "Admins can manage inter-floor connections"
    ON public.inter_floor_connections FOR ALL
    USING (public.is_admin());

# Supabase Setup Guide for Indoor Navigation & SLAM

This folder contains the complete database schema, RLS policies, and seed data for the Indoor Navigation system.

---

## 1. Execute SQL Migrations

1. Go to your **Supabase Dashboard** -> **SQL Editor**.
2. Run the migration script in:
   `supabase/migrations/20261027_init_indoor_nav.sql`
3. Run the initial seed script in:
   `supabase/seed.sql`

---

## 2. Configure Storage Buckets

1. In Supabase Dashboard, navigate to **Storage** -> **Create new bucket**:
   - Bucket Name: `floor_maps`
     - Public bucket: **ON** (Allows visitors to download floor plan images)
     - Allowed MIME types: `image/png, image/jpeg, image/webp`
   - Bucket Name: `landmark_images`
     - Public bucket: **ON**
     - Allowed MIME types: `image/png, image/jpeg, image/webp`

2. Add Storage Policies for both buckets:
   - **SELECT**: Allow public (`true`)
   - **INSERT / UPDATE / DELETE**: Allow authenticated users with admin role (`auth.role() = 'authenticated'`)

---

## 3. Create Admin User

1. In Supabase Dashboard, go to **Authentication** -> **Users** -> **Add User**.
2. Create an admin user with an email and password (e.g. `admin@indoor-nav.com`).
3. In **SQL Editor**, run:
   ```sql
   INSERT INTO public.admin_profiles (user_id, email, role)
   VALUES ('<USER_UUID_FROM_AUTH_USERS>', 'admin@indoor-nav.com', 'admin');
   ```

---

## 4. Flutter App Configuration

Open `lib/config/supabase_config.dart` in the Flutter project:
```dart
class SupabaseConfig {
  static const String supabaseUrl = 'https://YOUR_PROJECT_ID.supabase.co';
  static const String supabaseAnonKey = 'YOUR_ANON_PUBLIC_KEY';
}
```
*Note: Never place your Supabase `service_role` secret in the client app! The app only uses the public Anon Key and authenticates via Supabase Auth.*

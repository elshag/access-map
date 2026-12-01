-- Optional reference dataset ("existing dataset" the worker cross-references).
-- Invented demo places near central Yerevan, published but not yet rated:
-- their rating appears once 3 people report and agree.
insert into am_node (name, category, geom, source, status) values
  ('Demo Central Hospital', 'hospital', 'SRID=4326;POINT(44.5126 40.1811)', 'dataset', 'published'),
  ('Demo Polyclinic No. 3', 'clinic', 'SRID=4326;POINT(44.5035 40.1856)', 'dataset', 'published'),
  ('Demo Pharmacy Arabkir', 'pharmacy', 'SRID=4326;POINT(44.5201 40.1763)', 'dataset', 'published'),
  ('Demo Diagnostic Laboratory', 'laboratory', 'SRID=4326;POINT(44.5089 40.1905)', 'dataset', 'published');

/* Additional database functions for openstreetmap-carto */

/* Access functions below adapted from https://github.com/imagico/osm-carto-alternative-colors/tree/591c861112b4e5d44badd108f4cd1409146bca0b/sql/roads.sql */

/* Simplified 'yes', 'destination', 'no', 'unrecognised', NULL scale for access restriction 
  'no' is returned if the rendering for highway category does not support 'restricted'.
  NULL is functionally equivalent to 'yes', but indicates the absence of a restriction 
  rather than a positive access = yes. 'unrecognised' corresponds to an uninterpretable 
  access restriction e.g. access=unknown or motorcar=occasionally */
CREATE OR REPLACE FUNCTION carto_int_access(accessvalue text, allow_restricted boolean)
	RETURNS text
	LANGUAGE SQL
	IMMUTABLE PARALLEL SAFE
AS $$
SELECT
	CASE
		WHEN accessvalue IN ('yes', 'designated', 'permissive') THEN 'yes'
		WHEN accessvalue IN ('destination',  'delivery', 'customers') THEN
			CASE WHEN allow_restricted = TRUE  THEN 'restricted' ELSE 'yes' END
		WHEN accessvalue IN ('no', 'permit', 'private', 'agricultural', 'forestry', 'agricultural;forestry') THEN 'no'
		WHEN accessvalue IS NULL THEN NULL
		ELSE 'unrecognised'
	END
$$;

/* Try to promote path to cycleway (if bicycle allowed), then bridleway (if horse)
   This duplicates existing behaviour where designated access is required */
CREATE OR REPLACE FUNCTION carto_path_type(bicycle text, horse text)
	RETURNS text
	LANGUAGE SQL
	IMMUTABLE PARALLEL SAFE
AS $$
SELECT
	CASE
		WHEN bicycle IN ('designated') THEN 'cycleway'
		WHEN horse IN ('designated') THEN 'bridleway'
		ELSE 'path'
	END
$$;

/* Return int_access value which will be used to determine access marking.
   Return values are documented above for carto_int_access function.

   Note that the code handling the promotion of highway=path assumes that
   promotion to cycleway or bridleway is based on the value of bicycle or
   horse respectively. A more general formulation would be, for example,
   WHEN 'cycleway' THEN carto_int_access(COALESCE(NULLIF(bicycle, 'unknown'), "access"), FALSE) */
CREATE OR REPLACE FUNCTION carto_highway_int_access(highway text, "access" text, foot text, bicycle text, horse text, motorcar text, motor_vehicle text, vehicle text)
  RETURNS text
  LANGUAGE SQL
  IMMUTABLE PARALLEL SAFE
AS $$
SELECT
	CASE
		WHEN highway IN ('motorway', 'motorway_link', 'trunk', 'trunk_link', 'primary', 'primary_link', 'secondary',
					 'secondary_link', 'tertiary', 'tertiary_link', 'residential', 'unclassified', 'living_street', 'service', 'road') THEN
			carto_int_access(
				COALESCE(
					NULLIF(motorcar, 'unknown'),
					NULLIF(motor_vehicle, 'unknown'),
					NULLIF(vehicle, 'unknown'),
					"access"), TRUE)
		WHEN highway = 'path' THEN
			CASE carto_path_type(bicycle, horse)
				WHEN 'cycleway' THEN carto_int_access(bicycle, FALSE)
				WHEN 'bridleway' THEN carto_int_access(horse, FALSE)
				ELSE carto_int_access(COALESCE(NULLIF(foot, 'unknown'), "access"), FALSE)
			END
		WHEN highway = 'pedestrian' THEN carto_int_access(COALESCE(NULLIF(foot, 'unknown'), "access"), TRUE)
		WHEN highway IN ('footway', 'steps') THEN carto_int_access(COALESCE(NULLIF(foot, 'unknown'), "access"), FALSE)
		WHEN highway = 'cycleway' THEN carto_int_access(COALESCE(NULLIF(bicycle, 'unknown'), "access"), FALSE)
		WHEN highway = 'bridleway' THEN carto_int_access(COALESCE(NULLIF(horse, 'unknown'), "access"), FALSE)
		ELSE carto_int_access("access", TRUE)
	END
$$;

CREATE OR REPLACE FUNCTION carto_highway_int_surface(surface text)
  RETURNS text
  LANGUAGE SQL
  IMMUTABLE PARALLEL SAFE
AS $$
SELECT
	CASE
		WHEN surface IN ('unpaved', 'compacted', 'dirt', 'earth', 'fine_gravel', 'grass', 'grass_paver', 'gravel', 'ground', 'mud', 'pebblestone', 'salt', 'sand', 'woodchips', 'clay', 'ice', 'snow') THEN 'unpaved'
		WHEN surface IN ('paved', 'asphalt', 'cobblestone', 'cobblestone:flattened', 'sett', 'concrete', 'concrete:lanes', 'concrete:plates', 'paving_stones', 'metal', 'wood', 'unhewn_cobblestone') THEN 'paved'
		ELSE NULL
	END
$$;

/* Convert a Mapnik scale_denominator to an integer Web Mercator zoom level.
   Adapted from https://github.com/mapbox/postgis-vt-util/blob/master/src/Z.sql
   Intended usage:
     WHERE Z(!scale_denominator!) < 17 */
CREATE OR REPLACE FUNCTION Z(scale_denominator numeric)
  RETURNS integer
  LANGUAGE SQL
  IMMUTABLE PARALLEL SAFE
  RETURNS NULL ON NULL INPUT
AS $$
SELECT
	CASE
		WHEN scale_denominator <= 0 OR scale_denominator > 600000000 THEN NULL
		ELSE CAST(ROUND(LOG(2, 559082264.028 / scale_denominator)) AS integer)
	END
END
$$;

/* Check minimum zoom levels for a few highway types in order to remove them from the result very early. */
CREATE OR REPLACE FUNCTION carto_highway_filter(highway TEXT, scale_denominator NUMERIC)
  RETURNS BOOLEAN
  LANGUAGE SQL
IMMUTABLE PARALLEL SAFE
AS $$
SELECT
  CASE WHEN highway IS NULL THEN FALSE
    WHEN highway = 'platform' AND Z(scale_denominator) < 16 THEN FALSE
    WHEN highway = 'service' AND Z(scale_denominator) < 14 THEN FALSE
    WHEN highway IN ('pedestrian', 'steps', 'footway') AND Z(scale_denominator) < 14 THEN FALSE
    WHEN highway IN ('path', 'cycleway', 'living_street', 'bridleway', 'bus_guideway') AND Z(scale_denominator) < 13 THEN FALSE
    ELSE TRUE
  END
$$;

CREATE OR REPLACE FUNCTION carto_amenity_points_medium(
  access TEXT,
  aeroway TEXT,
  amenity TEXT,
  barrier TEXT,
  boundary TEXT,
  building TEXT,
  highway TEXT,
  historic TEXT,
  landuse TEXT,
  leisure TEXT,
  man_made TEXT,
  military TEXT,
  "natural" TEXT,
  place TEXT,
  power TEXT,
  ref TEXT,
  religion TEXT,
  shop TEXT,
  tourism TEXT,
  waterway TEXT,
  tags HSTORE,
  way_area REAL
)
  RETURNS TEXT
  LANGUAGE SQL
  IMMUTABLE PARALLEL SAFE
AS $$
SELECT
  COALESCE(
    'aeroway_' || CASE WHEN aeroway IN ('apron', 'aerodrome') THEN aeroway END,
    'tourism_' || CASE WHEN tourism IN ('alpine_hut',
                                        'theme_park', 'wilderness_hut',
                                        'zoo') THEN tourism END,
    'amenity_' || CASE WHEN amenity IN ('college',
                                        'ferry_terminal', 'grave_yard',
                                        'hospital', 'kindergarten',
                                        'school',
                                        'university') THEN amenity END,
    'leisure_' || CASE WHEN leisure IN ('garden', 'golf_course', 'ice_rink', 'marina',
                                        'park', 'pitch',
                                        'stadium', 'swimming_pool', 'track') THEN leisure END,
    'power_' || CASE WHEN power IN ('plant', 'generator', 'substation') THEN power END,
    'man_made_' || CASE WHEN (man_made IN ('communications_tower', 'lighthouse', 'mast',
                                           'telescope', 'tower', 'wastewater_plant', 'water_works', 'works')
                                AND (tags->'location' NOT IN ('roof', 'rooftop') OR NOT (tags ? 'location'))) THEN man_made END,
    'landuse_' || CASE WHEN landuse IN ('reservoir', 'basin', 'recreation_ground', 'village_green', 'quarry', 'vineyard', 'orchard', 'cemetery',
                                        'residential', 'garages', 'meadow', 'grass', 'allotments', 'forest', 'farmyard', 'farmland',
                                        'greenhouse_horticulture', 'retail', 'industrial', 'railway', 'commercial', 'brownfield', 'landfill',
                                        'construction', 'salt_pond', 'military', 'plant_nursery') THEN landuse END,
    'natural_' || CASE WHEN "natural" IN ('peak', 'volcano', 'saddle', 'cave_entrance') AND way_area IS NULL THEN "natural" END,
    'natural_' || CASE WHEN "natural" IN ('wood', 'water', 'mud', 'wetland', 'bay', 'spring', 'scree', 'shingle', 'bare_rock', 'sand', 'heath',
                                          'grassland', 'scrub', 'beach', 'glacier', 'strait', 'cape', 'reef')
                                          THEN "natural" END,
    'mountain_pass' || CASE WHEN tags->'mountain_pass' IN ('yes') THEN '' END, -- after natural=saddle to give priority to that tag on the same node
    'waterway_' || CASE WHEN "waterway" IN ('waterfall') AND way_area IS NULL THEN waterway END,
    'place_' || CASE WHEN place IN ('island', 'islet') THEN place END,
    'historic_' || CASE WHEN historic IN ('castle')
                  THEN historic END,
    'military_'|| CASE WHEN military IN ('danger_area') THEN military END,
    'highway_' || CASE WHEN highway IN ('services', 'rest_area') THEN highway END,
    --'highway_'|| CASE WHEN tags->'ford' IN ('yes', 'stepping_stones') AND way_area IS NULL THEN 'ford' END,
    'boundary_' || CASE WHEN boundary IN ('aboriginal_lands', 'national_park')
                              OR (boundary = 'protected_area' AND tags->'protect_class' IN ('1','1a','1b','2','3','4','5','6'))
                              THEN boundary END,
    'leisure_' || CASE WHEN leisure IN ('nature_reserve') THEN leisure END,
    'waterway_' || CASE WHEN waterway IN ('dam', 'weir', 'dock') THEN waterway END,
    'amenity_' || CASE WHEN amenity IN ('bicycle_parking', 'motorcycle_parking') THEN amenity END,
    'amenity_' || CASE WHEN amenity IN ('parking') AND (tags->'parking' NOT IN ('underground') OR (tags->'parking') IS NULL) THEN amenity END,
    'amenity_' || CASE WHEN amenity IN ('parking_entrance')
                            AND tags->'parking' IN ('multi-storey', 'underground')
                            AND (access IS NULL OR access NOT IN ('private', 'no', 'customers', 'permit', 'delivery'))
                            AND way_area IS NULL
                       THEN amenity END
  ) AS feature
$$;

/* Same as carto_amenity_points_medium but just returning a boolean and skipping string concatenation. */
CREATE OR REPLACE FUNCTION carto_amenity_points_medium_filter(
  access TEXT,
  aeroway TEXT,
  amenity TEXT,
  barrier TEXT,
  boundary TEXT,
  building TEXT,
  highway TEXT,
  historic TEXT,
  landuse TEXT,
  leisure TEXT,
  man_made TEXT,
  military TEXT,
  "natural" TEXT,
  place TEXT,
  power TEXT,
  ref TEXT,
  religion TEXT,
  shop TEXT,
  tourism TEXT,
  waterway TEXT,
  tags HSTORE,
  way_area REAL
)
  RETURNS BOOLEAN
  LANGUAGE SQL
  IMMUTABLE PARALLEL SAFE
AS $$
SELECT
  aeroway IN ('apron', 'aerodrome')
  OR tourism IN ('alpine_hut', 'theme_park', 'wilderness_hut', 'zoo')
  OR amenity IN ('college', 'ferry_terminal', 'grave_yard', 'hospital',
    'kindergarten', 'school', 'university')
  OR leisure IN ('garden', 'golf_course', 'ice_rink', 'marina', 'park',
      'pitch', 'stadium', 'swimming_pool', 'track')
  OR power IN ('plant', 'generator', 'substation')
  OR (
    man_made IN ('communications_tower', 'lighthouse', 'mast', 'telescope',
      'tower', 'wastewater_plant', 'water_works', 'works')
    AND (tags->'location' NOT IN ('roof', 'rooftop') OR NOT (tags ? 'location'))
  )
  OR landuse IN ('reservoir', 'basin', 'recreation_ground', 'village_green',
      'quarry', 'vineyard', 'orchard', 'cemetery', 'residential', 'garages',
      'meadow', 'grass', 'allotments', 'forest', 'farmyard', 'farmland',
      'greenhouse_horticulture', 'retail', 'industrial', 'railway',
      'commercial', 'brownfield', 'landfill', 'construction', 'salt_pond',
      'military', 'plant_nursery')
  OR ("natural" IN ('peak', 'volcano', 'saddle', 'cave_entrance') AND way_area IS NULL)
  OR "natural" IN ('wood', 'water', 'mud', 'wetland', 'bay', 'spring',
      'scree', 'shingle', 'bare_rock', 'sand', 'heath', 'grassland', 'scrub',
      'beach', 'glacier', 'strait', 'cape', 'reef')
  OR tags @> 'mountain_pass=>yes'::hstore
  OR ("waterway" IN ('waterfall') AND way_area IS NULL)
  OR place IN ('island', 'islet')
  OR historic IN ('castle')
  OR military IN ('danger_area')
  OR highway IN ('services', 'rest_area')
  OR boundary IN ('aboriginal_lands', 'national_park')
  OR (boundary = 'protected_area' AND tags->'protect_class' IN ('1','1a','1b','2','3','4','5','6'))
  OR leisure IN ('nature_reserve')
  OR waterway IN ('dam', 'weir', 'dock')
  OR amenity IN ('bicycle_parking', 'motorcycle_parking')
  OR amenity IN ('parking') AND (NOT tags?'parking' OR tags->'parking' NOT IN ('underground'))
  OR (amenity IN ('parking_entrance')
    AND tags->'parking' IN ('multi-storey', 'underground')
    AND (access IS NULL OR access NOT IN ('private', 'no', 'customers', 'permit', 'delivery'))
    AND way_area IS NULL
  )
$$;

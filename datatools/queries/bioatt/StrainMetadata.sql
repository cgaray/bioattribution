SELECT
	sample.accession_id AS "NCBI Accession",
	sample.isolate,
	sample.isolation_source AS "Isolation Source",
	sample.computed_strain_name AS "Strain",
	sample.computed_serovar AS "Serovar",
	collection.collection_year,
	sample.organism AS organism_name,
	sample_owner.institution AS "Submitting Institution",
	sample.sra AS "SRA",
	collection.geo_loc_name AS location,
	project.project_title
FROM 
	sample
	-- owner has one row per contact; take one institution per sample so samples are not repeated
	LEFT OUTER JOIN (SELECT owner.sample_id, MIN(owner.institution) AS institution
	                 FROM owner GROUP BY owner.sample_id) sample_owner
		ON (sample.sample_id = sample_owner.sample_id)
	LEFT OUTER JOIN collection ON (sample.sample_id = collection.sample_id)
	LEFT OUTER JOIN project_sample ON (sample.sample_id = project_sample.sample_id)
	LEFT OUTER JOIN project ON (project_sample.project_id = project.project_id)

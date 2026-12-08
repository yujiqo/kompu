use std::fmt;

pub struct Config {
    pub database_url: String,
    pub steam_api_key: String,
    pub public_url: String,
    pub bind_addr: String,
    pub web_dir: String,
}

impl Config {
    pub fn from_env() -> Result<Config, String> {
        Ok(Config {
            database_url: required("DATABASE_URL")?,
            steam_api_key: required("STEAM_API_KEY")?,
            public_url: required("PUBLIC_URL")?.trim_end_matches('/').to_string(),
            bind_addr: required("BIND_ADDR")?,
            web_dir: std::env::var("WEB_DIR").unwrap_or_else(|_| "../web".to_string()),
        })
    }
}

fn required(name: &str) -> Result<String, String> {
    match std::env::var(name) {
        Ok(value) if !value.trim().is_empty() => Ok(value),
        _ => Err(format!("missing environment variable {name}")),
    }
}

// written by hand so the steam key and the db password never end up in a log
impl fmt::Debug for Config {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Config")
            .field("database_url", &"<hidden>")
            .field("steam_api_key", &"<hidden>")
            .field("public_url", &self.public_url)
            .field("bind_addr", &self.bind_addr)
            .field("web_dir", &self.web_dir)
            .finish()
    }
}

import { useEffect, useState } from "react";
import { OWNER_EMAIL } from "../config";
import { supabase } from "./supabase";

/** True when the signed-in account is the album owner (the only one allowed to change memories). */
export function useOwner() {
  const [email, setEmail] = useState<string | null>(null);
  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => setEmail(data.session?.user.email ?? null));
    const { data } = supabase.auth.onAuthStateChange((_e, session) => setEmail(session?.user.email ?? null));
    return () => data.subscription.unsubscribe();
  }, []);
  return { email, isOwner: !!email && email.toLowerCase() === OWNER_EMAIL.toLowerCase() };
}
